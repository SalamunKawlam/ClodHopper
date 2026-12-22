package main

// Conversation threads. Each message in a conversation file records the
// message it follows (parentUuid; across a context compaction,
// logicalParentUuid). Same rules as the Windows app's ClaudeAccountsCore.ps1.

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

type msgMeta struct {
	assistant, side bool
	stamp           string
}

type threadFile struct {
	path, cli string
	size      int64
	written   time.Time
	links     map[string]string // message -> the one it follows ("" = none)
	fields    map[string]string // message -> the field that linked it
	meta      map[string]msgMeta
}

// ---- Fast line scanner: reads only top-level ids, skips message text ----

func skipWs(s []byte, i int) int {
	for i < len(s) && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n') {
		i++
	}
	return i
}

// At an opening quote: the string's content, whether it has escapes, and the
// position after it (-1 if unfinished).
func stringSpan(s []byte, i int) ([]byte, bool, int) {
	i++
	start, esc := i, false
	for i < len(s) {
		switch s[i] {
		case '\\':
			esc = true
			i += 2
			continue
		case '"':
			return s[start:i], esc, i + 1
		}
		i++
	}
	return nil, false, -1
}

func skipValue(s []byte, i int) int {
	if s[i] == '"' {
		_, _, e := stringSpan(s, i)
		return e
	}
	if s[i] == '{' || s[i] == '[' {
		depth := 0
		for i < len(s) {
			switch s[i] {
			case '"':
				_, _, e := stringSpan(s, i)
				if e < 0 {
					return -1
				}
				i = e
				continue
			case '{', '[':
				depth++
			case '}', ']':
				depth--
				if depth == 0 {
					return i + 1
				}
			}
			i++
		}
		return -1
	}
	for i < len(s) && !strings.ContainsRune(",}] \t\r", rune(s[i])) {
		i++
	}
	return i
}

var tailRe = regexp.MustCompile(`"tailUuid"\s*:\s*"([^"\\]{1,64})"`)

func (t *threadFile) line(s []byte, tails map[string]string) {
	i := skipWs(s, 0)
	if i >= len(s) || s[i] != '{' {
		return
	}
	i++
	var uuid, parent, logical, typ, stamp, tail string
	side, closed := false, false
	for i < len(s) {
		i = skipWs(s, i)
		if i >= len(s) {
			break
		}
		if s[i] == '}' {
			closed = true
			break
		}
		if s[i] == ',' {
			i++
			continue
		}
		if s[i] != '"' {
			return
		}
		key, kesc, e := stringSpan(s, i)
		if e < 0 {
			return
		}
		i = skipWs(s, e)
		if i >= len(s) || s[i] != ':' {
			return
		}
		i = skipWs(s, i+1)
		if i >= len(s) {
			return
		}
		name := ""
		if !kesc {
			name = string(key)
		}
		start := i
		i = skipValue(s, i)
		if i < 0 {
			return
		}
		v := s[start:min(i, len(s))]
		str := ""
		if len(v) >= 2 && v[0] == '"' && bytes.IndexByte(v, '\\') < 0 {
			str = string(v[1 : len(v)-1])
		}
		switch name {
		case "uuid":
			uuid = str
		case "parentUuid":
			parent = str
		case "logicalParentUuid":
			logical = str
		case "type":
			typ = str
		case "timestamp":
			stamp = str
		case "isSidechain":
			side = len(v) > 0 && v[0] == 't'
		case "compactMetadata":
			if m := tailRe.FindSubmatch(v); m != nil {
				tail = string(m[1])
			}
		}
	}
	if !closed || uuid == "" {
		return
	}
	switch {
	case parent != "":
		t.links[uuid], t.fields[uuid] = parent, "parentUuid"
	case logical != "":
		t.links[uuid], t.fields[uuid] = logical, "logicalParentUuid"
	default:
		t.links[uuid], t.fields[uuid] = "", "parentUuid"
	}
	t.meta[uuid] = msgMeta{typ == "assistant", side, stamp}
	if tail != "" {
		tails[uuid] = tail
	} else {
		delete(tails, uuid)
	}
}

// The links of one conversation file (nil if there's no such file).
func (c *Core) transcript(cli string) (*threadFile, error) {
	path, ok := c.transcripts[strings.ToLower(cli)]
	if !ok {
		return nil, nil
	}
	fi, err := os.Stat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	if t := c.cache[path]; t != nil && t.size == fi.Size() && t.written.Equal(fi.ModTime()) {
		return t, nil
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	t := &threadFile{path: path, cli: strings.TrimSuffix(filepath.Base(path), ".jsonl"), size: fi.Size(), written: fi.ModTime(),
		links: map[string]string{}, fields: map[string]string{}, meta: map[string]msgMeta{}}
	tails := map[string]string{}
	r := bufio.NewReaderSize(f, 1<<20)
	var long []byte
	for {
		part, err := r.ReadSlice('\n')
		if err == bufio.ErrBufferFull {
			long = append(long, part...)
			continue
		}
		if err == io.EOF {
			break // an unfinished last line is still being written
		}
		if err != nil {
			return nil, err
		}
		if len(long) > 0 {
			long = append(long, part...)
			t.line(long, tails)
			long = long[:0]
		} else {
			t.line(part, tails)
		}
	}
	// A compaction line can name a message that was never written to the file;
	// then it continues from the last message the compaction kept. (Field
	// "tailUuid": such links are never edited.)
	type fix struct{ u, to string }
	var fixes []fix
	for u, to := range tails {
		lp := t.links[u]
		_, has := t.links[lp]
		_, hasTail := t.links[to]
		if lp != "" && !has && hasTail && to != u {
			fixes = append(fixes, fix{u, to})
		}
	}
	for _, x := range fixes {
		t.links[x.u], t.fields[x.u] = x.to, "tailUuid"
	}
	c.cache[path] = t
	return t, nil
}

// The newest assistant reply (not in a side thread) that continues on from
// leaf, or leaf itself. (A reply cut short has no chat card pointing at it.)
func threadTip(kids map[string][]string, meta map[string]msgMeta, leaf string) string {
	best, stamp := leaf, meta[leaf].stamp
	seen := map[string]bool{}
	queue := []string{leaf}
	for len(queue) > 0 {
		x := queue[0]
		queue = queue[1:]
		for _, k := range kids[x] {
			if seen[k] {
				continue
			}
			seen[k] = true
			m := meta[k]
			if m.side {
				continue
			}
			if m.assistant && m.stamp > stamp {
				best, stamp = k, m.stamp
			}
			queue = append(queue, k)
		}
	}
	return best
}

// True if message earlier is on the thread that leads up to later.
func follows(links map[string]string, earlier, later string) bool {
	x := later
	for n := 0; x != "" && n < 1000000; n++ {
		if x == earlier {
			return true
		}
		x = links[x]
	}
	return false
}

type join struct{ Path, Node, Field, Old, New string }

type resolved struct {
	best        *card
	joins       []join
	problem     string
	split       map[string]bool
	tip, tipCli string
	ends        []*card           // one card per version, oldest first
	all         map[string]string // message -> the one it follows, after the joins
	files       []*threadFile
}

// The conversation file that holds the end of card k's chat.
func (r *resolved) fileOf(k *card) string {
	for _, f := range r.files {
		if _, ok := f.links[k.eff]; ok {
			return f.cli
		}
	}
	return k.leafCli
}

// True if old is only what the chat looked like before newer moved on to
// another conversation file (say, after a rewind) and nothing was added since.
func (r *resolved) replaced(old, newer *card, meta map[string]msgMeta) bool {
	at, err := time.Parse(time.RFC3339, meta[old.eff].stamp)
	if err != nil {
		return false
	}
	for _, f := range r.files {
		if _, ok := f.links[old.eff]; ok && float64(at.UnixMilli()) <= newer.left[strings.ToLower(f.cli)] {
			return true
		}
	}
	return false
}

func cardNewer(a, b *card) bool {
	if a.progress != b.progress {
		return a.progress > b.progress
	}
	return a.written.After(b.written)
}

// Works out, for one chat's cards, which shows the whole chat, which branches
// must be joined first so one thread shows it all, and where that thread ends.
func (c *Core) resolve(cards []*card) (*resolved, error) {
	newest := cards[0]
	for _, k := range cards {
		if cardNewer(k, newest) {
			newest = k
		}
		k.eff = k.leaf
	}
	r := &resolved{best: newest, split: map[string]bool{}}
	noThread := func() (*resolved, error) { r.tip, r.tipCli = newest.leaf, newest.leafCli; return r, nil }

	var files []*threadFile
	seen := map[string]bool{}
	for _, k := range cards {
		if k.leaf == "" {
			continue
		}
		for _, cli := range []string{k.leafCli, k.cli} {
			if cli == "" || seen[strings.ToLower(cli)] {
				continue
			}
			seen[strings.ToLower(cli)] = true
			t, err := c.transcript(cli)
			if err != nil {
				return nil, err
			}
			if t != nil {
				cp := *t
				files = append(files, &cp)
			}
		}
	}
	if len(files) == 0 {
		return noThread()
	}
	all, meta := map[string]string{}, map[string]msgMeta{}
	for _, f := range files {
		for u, p := range f.links {
			all[u] = p
		}
		for u, m := range f.meta {
			meta[u] = m
		}
	}
	kids := map[string][]string{}
	for u, p := range all {
		if p != "" {
			kids[p] = append(kids[p], u)
		}
	}
	has := func(m string) bool { _, ok := all[m]; return ok }

	// Where each card's chat really ends, and one card per distinct end.
	byLeaf := map[string]*card{}
	for _, k := range cards {
		if k.leaf != "" && has(k.leaf) {
			k.eff = threadTip(kids, meta, k.leaf)
		}
		// At the same end, a card on an account's list goes before one that isn't
		// (which no sync updates, so it could look different forever).
		if was := byLeaf[k.eff]; k.eff != "" && (was == nil || k.hidden != was.hidden && was.hidden || k.hidden == was.hidden && cardNewer(k, was)) {
			byLeaf[k.eff] = k
		}
	}
	var ordered []*card
	for leaf, k := range byLeaf {
		if has(leaf) {
			ordered = append(ordered, k)
		}
	}
	sort.Slice(ordered, func(i, j int) bool {
		a, b := ordered[i], ordered[j]
		if sa, sb := meta[a.eff].stamp, meta[b.eff].stamp; sa != sb {
			return sa < sb
		}
		if a.progress != b.progress {
			return a.progress < b.progress
		}
		if !a.written.Equal(b.written) {
			return a.written.Before(b.written)
		}
		return a.eff < b.eff
	})
	if len(ordered) == 0 {
		return noThread()
	}
	r.ends, r.all, r.files = ordered, all, files
	past := map[string]bool{} // ends that a later version replaced
	cur := ordered[0]
	for _, next := range ordered[1:] {
		if follows(all, cur.eff, next.eff) {
			cur = next // cur was just behind
			continue
		}
		if follows(all, next.eff, cur.eff) {
			continue
		}
		var file *threadFile
		for _, f := range files {
			_, a := f.links[cur.eff]
			_, b := f.links[next.eff]
			if a && b {
				file = f
				break
			}
		}
		if file == nil && r.replaced(cur, next, meta) {
			past[cur.eff] = true
			cur = next
			continue
		}
		if file == nil && r.replaced(next, cur, meta) {
			past[next.eff] = true
			continue
		}
		// Split: each account added different messages after a shared point.
		r.split[cur.eff], r.split[next.eff] = true, true
		if file == nil {
			r.problem = "its two versions are in different conversation files"
			return r, nil
		}
		onCur := map[string]bool{}
		for x, n := cur.eff, 0; x != "" && n < 1000000; n++ {
			onCur[x] = true
			x = file.links[x]
		}
		first, x := "", next.eff
		for n := 0; x != "" && !onCur[x] && n < 1000000; n++ {
			first = x
			x = file.links[x]
		}
		if x == "" || first == "" {
			r.problem = "its two versions share no starting point"
			return r, nil
		}
		// Link the first message of the newer branch on after the end of the
		// older one. Every message of both branches stays in the thread.
		r.joins = append(r.joins, join{file.path, first, file.fields[first], x, cur.eff})
		links := make(map[string]string, len(file.links)) // never change the cached copy
		for u, p := range file.links {
			links[u] = p
		}
		links[first] = cur.eff
		file.links = links
		all[first] = cur.eff
		cur = next
	}
	r.best, r.tip = cur, cur.eff
	r.tipCli = r.fileOf(cur)
	// Safety: every card's own last message must be on the final thread, or on
	// a version that was replaced.
	for _, k := range cards {
		if k.leaf != "" && has(k.leaf) && !follows(all, k.leaf, r.tip) && !past[k.eff] {
			r.problem = "its versions could not be lined up safely"
			return r, nil
		}
	}
	return r, nil
}

var plainID = regexp.MustCompile(`^[0-9A-Za-z-]+$`)

// Changes which message one message follows. Overwrites only the old id with
// the new one (same length), in place: nothing another program appends at the
// same moment is lost. Writes nothing if anything is off.
func (c *Core) setLink(j join, from, to string) error {
	if j.Field != "parentUuid" && j.Field != "logicalParentUuid" {
		return errors.New("this message's link can't be changed; left as it was")
	}
	if len(from) != len(to) || !plainID.MatchString(from) || !plainID.MatchString(to) {
		return errors.New("unexpected message ids; left as it was")
	}
	f, err := os.OpenFile(j.Path, os.O_RDWR, 0)
	if err != nil {
		return err
	}
	defer f.Close()
	data, err := io.ReadAll(f)
	if err != nil {
		return err
	}
	prefix := []byte(`"` + j.Field + `":"`)
	needle := append(append([]byte{}, prefix...), []byte(from+`"`)...)
	at, pos := int64(-1), 0
	for pos < len(data) {
		nl := bytes.IndexByte(data[pos:], '\n')
		if nl < 0 {
			break // a line still being written
		}
		line := data[pos : pos+nl]
		if bytes.Contains(line, []byte(j.Node)) {
			var d map[string]json.RawMessage
			if json.Unmarshal(bytes.TrimPrefix(line, []byte("\xef\xbb\xbf")), &d) == nil && rawStr(d["uuid"]) == j.Node {
				if at >= 0 {
					return fmt.Errorf("message %s appears twice in the conversation file", j.Node)
				}
				if rawStr(d[j.Field]) != from {
					return fmt.Errorf("message %s isn't linked the way this run expected", j.Node)
				}
				idx := -1
				if j.Field == "parentUuid" && bytes.HasPrefix(line, append([]byte("{"), needle...)) {
					idx = 1
				} else if bytes.Count(line, needle) == 1 {
					idx = bytes.Index(line, needle)
				}
				if idx < 0 {
					return fmt.Errorf("couldn't find the exact link to change for message %s", j.Node)
				}
				at = int64(pos + idx + len(prefix))
			}
		}
		pos += nl + 1
	}
	if at < 0 {
		return fmt.Errorf("message %s wasn't found in the conversation file", j.Node)
	}
	// Check the bytes once more right where they'll be written, then write.
	check := make([]byte, len(from))
	if _, err := f.ReadAt(check, at); err != nil {
		return err
	}
	if string(check) != from {
		return errors.New("the conversation file changed while syncing; left as it was")
	}
	if _, err := f.WriteAt([]byte(to), at); err != nil {
		return err
	}
	delete(c.cache, j.Path)
	return f.Sync()
}
