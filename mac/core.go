package main

// Accounts, chat cards, sync plans and undo. Each account has its own chat
// "cards" (local_*.json); the conversations are shared files in
// ~/.claude/projects. Same rules as the Windows app.

import (
	"bytes"
	"crypto/sha1"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"math/rand"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Core struct {
	Root        string // Claude's claude-code-sessions folder
	AppDir      string // Claude's data folder (holds config.json)
	Projects    string // ~/.claude/projects
	Store       string // this app's own folder
	ClaudeLog   string // Claude's own log
	transcripts map[string]string
	cache       map[string]*threadFile
	trash       func(string) error
	running     func() bool
	looksMu     sync.Mutex
}

func (c *Core) manifest() string {
	return filepath.Join(c.AppDir, "claude-code-sessions_last-sync.txt")
}
func (c *Core) namesPath() string {
	return filepath.Join(c.AppDir, "claude-code-sessions_account-names.json")
}

// ---- JSON objects that keep every field, in order, exactly as written ----

type field struct {
	Key string
	Val json.RawMessage
}
type object struct{ fields []field }

func parseObject(data []byte) (*object, error) {
	dec := json.NewDecoder(bytes.NewReader(bytes.TrimPrefix(data, []byte("\xef\xbb\xbf"))))
	tok, err := dec.Token()
	if err != nil {
		return nil, err
	}
	if tok != json.Delim('{') {
		return nil, errors.New("not a JSON object")
	}
	o := &object{}
	for dec.More() {
		k, err := dec.Token()
		if err != nil {
			return nil, err
		}
		var v json.RawMessage
		if err := dec.Decode(&v); err != nil {
			return nil, err
		}
		o.fields = append(o.fields, field{k.(string), v})
	}
	_, err = dec.Token()
	return o, err
}

func readObject(path string) (*object, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return parseObject(b)
}

func (o *object) get(k string) json.RawMessage {
	for _, f := range o.fields {
		if f.Key == k {
			return f.Val
		}
	}
	return nil
}
func (o *object) set(k string, v json.RawMessage) {
	for i := range o.fields {
		if o.fields[i].Key == k {
			o.fields[i].Val = v
			return
		}
	}
	o.fields = append(o.fields, field{k, v})
}
func (o *object) del(k string) {
	for i := range o.fields {
		if o.fields[i].Key == k {
			o.fields = append(o.fields[:i], o.fields[i+1:]...)
			return
		}
	}
}
func (o *object) str(k string) string { return rawStr(o.get(k)) }
func (o *object) bytes() []byte {
	var b bytes.Buffer
	b.WriteByte('{')
	for i, f := range o.fields {
		if i > 0 {
			b.WriteByte(',')
		}
		b.Write(quote(f.Key))
		b.WriteByte(':')
		b.Write(f.Val)
	}
	b.WriteByte('}')
	return b.Bytes()
}
func quote(s string) []byte {
	var b bytes.Buffer
	e := json.NewEncoder(&b)
	e.SetEscapeHTML(false)
	e.Encode(s)
	return bytes.TrimSpace(b.Bytes())
}
func rawStr(v json.RawMessage) string {
	var s string
	if len(v) == 0 || json.Unmarshal(v, &s) != nil {
		return ""
	}
	return s
}

// Writes a file whole or not at all.
func writeFile(path string, data []byte, mode os.FileMode) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	if fi, err := os.Stat(path); err == nil {
		mode = fi.Mode().Perm()
	}
	tmp := path + ".switch-tmp"
	if err := os.WriteFile(tmp, data, mode); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		os.Remove(tmp)
		return err
	}
	return nil
}

func exists(p string) bool { _, err := os.Lstat(p); return err == nil }

func copyFile(from, to string) error {
	fi, err := os.Stat(from)
	if err != nil {
		return err
	}
	b, err := os.ReadFile(from)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(to), 0o700); err != nil {
		return err
	}
	return os.WriteFile(to, b, fi.Mode().Perm())
}

func copyTree(from, to string) error {
	return filepath.WalkDir(from, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(from, p)
		if err != nil {
			return err
		}
		dst := filepath.Join(to, rel)
		if d.IsDir() {
			return os.MkdirAll(dst, 0o700)
		}
		if !d.Type().IsRegular() {
			return nil // sockets and links aren't data
		}
		return copyFile(p, dst)
	})
}

// ---- Finding Claude's data ----

var claudeName = regexp.MustCompile(`(?i)claude|anthropic`)

// The Code-tab chat folder inside support (~/Library/Application Support):
// the most recently used one, or where Claude will create it. "" if Claude
// has never run here.
func findRoot(support string) string {
	best, bestAt := "", time.Time{}
	var look func(dir string, depth int)
	look = func(dir string, depth int) {
		ents, _ := os.ReadDir(dir)
		for _, e := range ents {
			if !e.IsDir() {
				continue
			}
			p := filepath.Join(dir, e.Name())
			if e.Name() == "claude-code-sessions" {
				at := time.Time{}
				filepath.WalkDir(p, func(_ string, d fs.DirEntry, err error) error {
					if err == nil {
						if fi, e := d.Info(); e == nil && fi.ModTime().After(at) {
							at = fi.ModTime()
						}
					}
					return nil
				})
				if best == "" || at.After(bestAt) {
					best, bestAt = p, at
				}
			} else if depth > 0 && !strings.HasPrefix(e.Name(), "claude-code-sessions_") {
				look(p, depth-1)
			}
		}
	}
	tops, _ := os.ReadDir(support)
	fallback := ""
	for _, t := range tops {
		if !t.IsDir() || !claudeName.MatchString(t.Name()) || t.Name() == "ClaudeAccountSwitcher" {
			continue
		}
		dir := filepath.Join(support, t.Name())
		look(dir, 1)
		if exists(filepath.Join(dir, "config.json")) && (fallback == "" || t.Name() == "Claude") {
			fallback = filepath.Join(dir, "claude-code-sessions")
		}
	}
	if best == "" {
		return fallback
	}
	return best
}

func (c *Core) indexTranscripts() {
	c.transcripts = map[string]string{}
	when := map[string]time.Time{}
	if c.cache == nil {
		c.cache = map[string]*threadFile{}
	}
	filepath.WalkDir(c.Projects, func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || !strings.HasSuffix(d.Name(), ".jsonl") {
			return nil
		}
		fi, err := d.Info()
		if err != nil {
			return nil
		}
		k := strings.ToLower(strings.TrimSuffix(d.Name(), ".jsonl"))
		if _, ok := c.transcripts[k]; !ok || !fi.ModTime().Before(when[k]) { // newest copy wins
			c.transcripts[k], when[k] = p, fi.ModTime()
		}
		return nil
	})
}

// True if the conversation file is known to be gone.
func (c *Core) gone(cli string) bool {
	return len(c.transcripts) > 0 && c.transcripts[strings.ToLower(cli)] == ""
}

// ---- Cards and accounts ----

type card struct {
	path, account, org string
	session, cli       string
	leaf, leafCli, eff string
	title              string
	progress           float64
	written            time.Time
	deletedHere        bool
	hidden             bool               // in an organization that isn't open
	left               map[string]float64 // conversation files the chat moved on from (say, after a rewind), and when
}

type marker struct {
	path string
	at   float64
}

type account struct {
	id, path string
	active   string   // the organization it has open in Claude, if known
	orgs     []string // most recently used first
	cards    []*card
	clis     map[string]bool   // conversations it shows
	markers  map[string]marker // "deleted_<id>" files, by chat key
	deleted  map[string]marker // those not used since
}

// Claude only lists the chats of the organization that's open. A card in
// another one still counts as a source, but the account doesn't show it.
func (a *account) shows(k *card) bool {
	return k.account == a.id && (a.active == "" || strings.EqualFold(k.org, a.active))
}

func readCard(path string) *card {
	fi, err := os.Stat(path)
	if err != nil {
		return nil
	}
	o, err := readObject(path)
	if err != nil || o.str("cliSessionId") == "" {
		return nil
	}
	k := &card{path: path, written: fi.ModTime(), cli: o.str("cliSessionId"), session: o.str("sessionId"),
		leaf: o.str("lastAssistantUuid"), leafCli: o.str("lastAssistantCliSessionId"), title: o.str("title")}
	if strings.TrimSpace(k.title) == "" {
		k.title = "(untitled session)"
	}
	if strings.TrimSpace(k.session) == "" {
		k.session = strings.TrimSuffix(filepath.Base(path), ".json")
	}
	if strings.TrimSpace(k.leafCli) == "" {
		k.leafCli = k.cli
	}
	var prior []string
	var at map[string]float64
	json.Unmarshal(o.get("priorCliSessionIds"), &prior)
	json.Unmarshal(o.get("priorCliSessionLeftAt"), &at)
	k.left = map[string]float64{}
	for _, p := range prior {
		if at[p] > 0 {
			k.left[strings.ToLower(p)] = at[p]
		}
	}
	for _, n := range []string{"lastTurnEdgeAt", "lastActivityAt", "latestUserFrameAt"} {
		if v, err := strconv.ParseFloat(strings.Trim(string(o.get(n)), `"`), 64); err == nil && v > k.progress {
			k.progress = v
		}
	}
	return k
}

func (c *Core) accounts() ([]*account, error) {
	removed := c.removedAccounts()
	ents, err := os.ReadDir(c.Root)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	// Claude makes an account's folder only once it has a Code-tab chat, so
	// accounts signed in to here but not used in the Code tab are added too.
	active := c.activeOrgs()
	var ids []string
	seen := map[string]bool{}
	for _, e := range ents {
		if e.IsDir() {
			ids = append(ids, e.Name())
			seen[strings.ToLower(e.Name())] = true
		}
	}
	signIns := c.savedLogins()
	if here, _ := c.signedIn(); accountID.MatchString(here) {
		signIns[here] = true
	}
	for id := range signIns { // not from Claude's log: that also names accounts deleted here
		if k := strings.ToLower(id); active[k] != "" && !seen[k] {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	var out []*account
	for _, id := range ids {
		if removed[strings.ToLower(id)] {
			continue
		}
		a := &account{id: id, path: filepath.Join(c.Root, id), active: active[strings.ToLower(id)], clis: map[string]bool{}, markers: map[string]marker{}, deleted: map[string]marker{}}
		orgs, err := os.ReadDir(a.path)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return nil, err
		}
		at := map[string]time.Time{}
		for _, o := range orgs {
			if o.IsDir() {
				a.orgs = append(a.orgs, o.Name())
				if fi, err := o.Info(); err == nil {
					at[o.Name()] = fi.ModTime()
				}
			}
		}
		sort.SliceStable(a.orgs, func(i, j int) bool { return at[a.orgs[i]].After(at[a.orgs[j]]) })
		for _, org := range a.orgs {
			dir := filepath.Join(a.path, org)
			files, err := os.ReadDir(dir)
			if err != nil {
				return nil, err
			}
			for _, f := range files {
				p := filepath.Join(dir, f.Name())
				if f.IsDir() {
					continue
				}
				if strings.HasPrefix(f.Name(), "deleted_") {
					m := marker{path: p}
					if b, err := os.ReadFile(p); err == nil {
						m.at, _ = strconv.ParseFloat(strings.TrimSpace(string(b)), 64)
					}
					if fi, err := f.Info(); err == nil && m.at <= 0 {
						m.at = float64(fi.ModTime().UnixMilli())
					}
					a.markers[strings.ToLower("local_"+f.Name()[8:])] = m
				} else if strings.HasPrefix(f.Name(), "local_") && strings.HasSuffix(f.Name(), ".json") {
					if k := readCard(p); k != nil {
						k.org, k.account = org, a.id
						a.cards = append(a.cards, k)
						k.hidden = !a.shows(k)
						if !k.hidden {
							a.clis[strings.ToLower(k.cli)] = true
						}
					}
				}
			}
		}
		// A card older than its account's deleted mark was deleted there; one
		// used since wasn't.
		alive := map[string]bool{}
		for _, k := range a.cards {
			m, ok := a.markers[strings.ToLower(k.session)]
			k.deletedHere = ok && k.progress < m.at
			if !k.deletedHere {
				alive[strings.ToLower(k.session)] = true
			}
		}
		for key, m := range a.markers {
			if !alive[key] {
				a.deleted[key] = m
			}
		}
		out = append(out, a)
	}
	return out, nil
}

func group(accts []*account) (map[string][]*card, []string) {
	g := map[string][]*card{}
	for _, a := range accts {
		for _, k := range a.cards {
			key := strings.ToLower(k.session)
			g[key] = append(g[key], k)
		}
	}
	keys := make([]string, 0, len(g))
	for k := range g {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return g, keys
}

// The card the account shows for a chat (the one that got furthest).
func mine(cards []*card, a *account) *card {
	var m *card
	for _, k := range cards {
		if a.shows(k) && (m == nil || cardNewer(k, m)) {
			m = k
		}
	}
	return m
}

// What card m should be brought up to: the card to take, the last message to
// show and the file holding it. False if m already shows all it can.
func (r *resolved) want(m *card) (from *card, leaf, leafCli string, behind bool) {
	if r.problem == "" {
		return r.best, r.tip, r.tipCli, (r.tip != "" && r.tip != m.leaf) || (m.path != r.best.path && r.best.progress > m.progress)
	}
	// Versions that can't be joined: still bring m to the end of its own one.
	for i := len(r.ends) - 1; i >= 0; i-- {
		if e := r.ends[i]; follows(r.all, m.leaf, e.eff) {
			return e, e.eff, r.fileOf(e), e.eff != m.leaf
		}
	}
	return nil, "", "", false
}

// ---- How every chat stands in every account ----

type reach struct {
	Leaf     string  `json:"leaf"`
	Progress float64 `json:"progress"`
}
type chatRow struct {
	Key       string             `json:"key"`
	Title     string             `json:"title"`
	Progress  float64            `json:"progress"`
	Status    map[string]string  `json:"status"` // ok, behind, missing, split, stuck, gone, deleted
	Reach     map[string]reach   `json:"reach"`
	DeletedAt map[string]float64 `json:"deletedAt"`
	InOpen    bool               `json:"inOpen"` // the signed-in account has a file for it
}

func (c *Core) overview(accts []*account) ([]chatRow, error) {
	g, keys := group(accts)
	rows := []chatRow{}
	for _, key := range keys {
		var cards []*card
		for _, k := range g[key] {
			if !k.deletedHere {
				cards = append(cards, k)
			}
		}
		if len(cards) == 0 {
			continue
		}
		r, err := c.resolve(cards)
		if err != nil {
			return nil, err
		}
		gone := c.gone(r.best.cli)
		row := chatRow{key, r.best.title, r.best.progress, map[string]string{}, map[string]reach{}, map[string]float64{}, c.inOpenAccount(key)}
		for _, a := range accts {
			if m, ok := a.deleted[key]; ok {
				row.Status[a.id], row.DeletedAt[a.id] = "deleted", m.at
				continue
			}
			m := mine(cards, a)
			behind := false
			if m != nil && !gone {
				_, _, _, behind = r.want(m)
			}
			switch {
			case m == nil && (gone || a.clis[strings.ToLower(r.best.cli)]):
				row.Status[a.id] = "gone"
			case m == nil:
				row.Status[a.id] = "missing"
			case r.split[m.eff] && r.problem != "" && !behind:
				row.Status[a.id] = "stuck"
			case r.split[m.eff]:
				row.Status[a.id] = "split"
			case !behind:
				row.Status[a.id] = "ok"
			default:
				row.Status[a.id] = "behind"
			}
			if m != nil {
				row.Reach[a.id] = reach{m.eff, m.progress}
			}
		}
		rows = append(rows, row)
	}
	sort.SliceStable(rows, func(i, j int) bool { return rows[i].Progress > rows[j].Progress })
	return rows, nil
}

// ---- Plans ----

type action struct{ Kind, Account, Source, Dest, Leaf, LeafCli string }

type entry struct {
	Key, Title string
	Joins      []join
	Actions    []action
	Problem    string
}

// What to do so the accounts in to show every message. An account that deleted
// a chat doesn't get it back unless decided says 'restore' (or 'delete', to
// delete it everywhere); the other accounts still get it.
func (c *Core) plan(from, to []*account, decided map[string]string) ([]entry, int, error) {
	var involved []*account
	isFrom, seen := map[string]bool{}, map[string]bool{}
	for _, a := range from {
		isFrom[a.id] = true
	}
	for _, a := range append(append([]*account{}, from...), to...) {
		if !seen[a.id] {
			seen[a.id] = true
			involved = append(involved, a)
		}
	}
	g, keys := group(involved)
	var out []entry
	held := 0
	for _, key := range keys {
		cards := g[key]
		choice := decided[key]
		if choice == "delete" {
			// Off every account's list, the way Claude's own Delete does it.
			e := entry{Key: key, Title: cards[0].title}
			for _, k := range cards {
				mark := filepath.Join(filepath.Dir(k.path), "deleted_"+strings.TrimSuffix(filepath.Base(k.path), ".json")[6:])
				e.Actions = append(e.Actions, action{Kind: "Remove", Account: k.account, Dest: k.path, Source: mark})
			}
			out = append(out, e)
			continue
		}
		isDeleted, alive, inFrom := false, false, false
		for _, a := range involved {
			if _, ok := a.deleted[key]; ok {
				isDeleted = true
			}
		}
		for _, k := range cards {
			alive = alive || !k.deletedHere
			inFrom = inFrom || isFrom[k.account]
		}
		if isDeleted && choice != "restore" {
			if !alive {
				continue
			}
			held++
			var live []*card
			inFrom = false
			for _, k := range cards {
				if !k.deletedHere {
					live = append(live, k)
					inFrom = inFrom || isFrom[k.account]
				}
			}
			cards = live
		}
		if !inFrom {
			continue
		}
		r, err := c.resolve(cards)
		if err != nil {
			return nil, 0, err
		}
		gone := c.gone(r.best.cli)
		e := entry{Key: key, Title: r.best.title, Problem: r.problem}
		if choice == "restore" {
			for _, a := range involved {
				if m, ok := a.markers[key]; ok {
					e.Actions = append(e.Actions, action{Kind: "Unmark", Account: a.id, Dest: m.path})
				}
			}
		}
		for _, d := range to {
			if _, ok := d.deleted[key]; ok && choice != "restore" {
				continue
			}
			if m := mine(cards, d); m != nil {
				if src, leaf, leafCli, behind := r.want(m); behind && !gone {
					e.Actions = append(e.Actions, action{"Update", d.id, src.path, m.path, leaf, leafCli})
				}
				continue
			}
			if d.clis[strings.ToLower(r.best.cli)] || gone {
				continue
			}
			// Claude only lists the chats of the organization that's open, so
			// that one; if unknown, the source's organization if this account
			// has it, else its most recently used one.
			org := r.best.org
			if d.active != "" {
				org = d.active
			} else if len(d.orgs) > 0 {
				org = d.orgs[0]
				for _, o := range d.orgs {
					if o == r.best.org {
						org = o
					}
				}
			}
			dest := filepath.Join(d.path, org, filepath.Base(r.best.path))
			if !exists(dest) {
				e.Actions = append(e.Actions, action{"Add", d.id, r.best.path, dest, r.tip, r.tipCli})
			}
		}
		if !gone {
			e.Joins = r.joins
		}
		if len(e.Actions) > 0 || len(e.Joins) > 0 {
			out = append(out, e)
		}
	}
	return out, held, nil
}

// Card fields that belong to one account and survive a refresh.
var ownFields = []string{
	"lastFocusedAt", "isStarred", "isArchived",
	"remoteMcpServersConfig", "enabledMcpTools", "connectorKeyHolders",
	"bridgeSessionIds", "pinCopyId", "remoteControlAutoEligible", "remoteControlUserEnabled",
	"toolSurfaceSnapshot", "promptAppendSnapshot", "cliMcpAppServerNames",
	"terminalClaudeTabOrdinal", "workedElsewhereAt",
}

// The newer card's content, ending at leaf, keeping the old card's own fields.
func refreshedCard(newer, stale, leaf, leafCli string) ([]byte, error) {
	n, err := readObject(newer)
	if err != nil {
		return nil, err
	}
	if stale == "" && (leaf == "" || n.str("lastAssistantUuid") == leaf) {
		return os.ReadFile(newer) // nothing to change: an exact copy
	}
	if leaf != "" {
		n.set("lastAssistantUuid", quote(leaf))
		if leafCli != "" {
			n.set("lastAssistantCliSessionId", quote(leafCli))
		}
	}
	if stale != "" {
		s, err := readObject(stale)
		if err != nil {
			return nil, err
		}
		for _, f := range ownFields {
			if v := s.get(f); v != nil {
				n.set(f, v)
			} else {
				n.del(f)
			}
		}
	}
	return n.bytes(), nil
}

func fingerprint(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return fmt.Sprintf("%X", sha1.Sum(b))
}

type syncResult struct {
	Joined, Added, Updated, Failed, ChatsBack, ChatsDeleted, Held int
}

var errRunning = errors.New("Claude is open. Quit it first.")

// Claude keeps the chat list of the account it's signed in to in memory and
// writes it back, so that account's files only change while Claude is closed.
// It doesn't use the other accounts' files, so deleting a chat from those is fine
// while it's open. (Adding or updating isn't: that reads chats Claude may be writing.)
func (c *Core) fineWhileOpen(plan []entry) bool {
	here, err := c.signedIn()
	if err != nil || here == "" {
		return false
	}
	for _, e := range plan {
		if len(e.Joins) > 0 || len(e.Actions) == 0 {
			return false
		}
		for _, a := range e.Actions {
			if a.Kind != "Remove" || strings.EqualFold(a.Account, here) {
				return false
			}
		}
	}
	return true
}

// Whether the account Claude is signed in to has a file for this chat (also
// true when that can't be told), so Claude has to close before it's deleted.
func (c *Core) inOpenAccount(key string) bool {
	here, err := c.signedIn()
	if err != nil || here == "" {
		return true
	}
	orgs, _ := os.ReadDir(filepath.Join(c.Root, here))
	for _, o := range orgs {
		if exists(filepath.Join(c.Root, here, o.Name(), key+".json")) {
			return true
		}
	}
	return false
}

func (c *Core) runPlan(plan []entry) (r syncResult, err error) {
	open := c.running()
	if open && !c.fineWhileOpen(plan) {
		return r, errRunning
	}
	if len(plan) == 0 {
		return r, nil // leave the last sync's undo record alone
	}
	stamp := "claude-code-sessions_backup_" + time.Now().Format("20060102_150405")
	backup := filepath.Join(c.AppDir, stamp)
	for n := 2; exists(backup); n++ {
		backup = filepath.Join(c.AppDir, fmt.Sprintf("%s_%d", stamp, n))
	}
	save := func() error { return copyTree(c.Root, backup) }
	if open { // Claude may be writing in its own account's folder: only the ones that change
		save = func() error {
			for _, e := range plan {
				for _, a := range e.Actions {
					if to := filepath.Join(backup, a.Account); !exists(to) {
						if err := copyTree(filepath.Join(c.Root, a.Account), to); err != nil {
							return err
						}
					}
				}
			}
			return nil
		}
	}
	if err := save(); err != nil {
		os.RemoveAll(backup) // half a backup is no backup
		return r, fmt.Errorf("couldn't make a backup first, so nothing was changed: %w", err)
	}
	// Keep the 10 most recent backups.
	if olds, _ := filepath.Glob(filepath.Join(c.AppDir, "claude-code-sessions_backup_*")); len(olds) > 10 {
		sort.Strings(olds)
		for _, o := range olds[:len(olds)-10] {
			os.RemoveAll(o)
		}
	}
	saved := func(p string) string { return backup + strings.TrimPrefix(p, c.Root) }

	var log []string
	note := func(parts ...string) { log = append(log, strings.Join(parts, "\t")) }
	// The undo record is written even if something below fails part way.
	defer func() {
		if e := writeFile(c.manifest(), []byte(strings.Join(log, "\n")+"\n"), 0o600); e != nil && err == nil {
			err = e
		}
	}()
	copied := map[string]bool{}
	for _, e := range plan {
		joinOk := true
		for _, j := range e.Joins {
			jerr := error(nil)
			if !copied[j.Path] {
				jerr = copyFile(j.Path, filepath.Join(backup, "conversations", filepath.Base(filepath.Dir(j.Path))+"__"+filepath.Base(j.Path)))
				copied[j.Path] = jerr == nil
			}
			if jerr == nil {
				jerr = c.setLink(j, j.Old, j.New)
			}
			if jerr != nil {
				logf("couldn't join a chat: %v", jerr)
				joinOk = false
				r.Failed++
				break
			}
			// The size afterwards: if it has grown by undo time, the chat was
			// used since, and undo leaves it joined.
			fi, serr := os.Stat(j.Path)
			if serr != nil {
				return r, serr
			}
			note("JOINED", j.Path, j.Node, j.Field, j.Old, j.New, strconv.FormatInt(fi.Size(), 10))
		}
		if len(e.Joins) > 0 && joinOk {
			r.Joined++
		}
		back, gone := false, false
		for _, a := range e.Actions {
			switch a.Kind {
			case "Unmark":
				if exists(a.Dest) {
					if err := os.Remove(a.Dest); err != nil {
						return r, err
					}
					note("UNMARKED", a.Dest, saved(a.Dest))
				}
				back = true
			case "Remove":
				if !exists(saved(a.Dest)) {
					return r, errors.New("the backup of that chat is missing; nothing was deleted")
				}
				if !exists(a.Source) {
					if err := os.WriteFile(a.Source, []byte(strconv.FormatInt(time.Now().UnixMilli(), 10)), 0o600); err != nil {
						return r, err
					}
					note("MARKED", a.Source)
				}
				if err := os.Remove(a.Dest); err != nil {
					return r, err
				}
				note("REMOVED", a.Dest, saved(a.Dest))
				gone = true
			case "Update", "Add":
				if !joinOk { // pointing a card at a thread that wasn't joined would hide messages
					continue
				}
				stale := ""
				if a.Kind == "Update" {
					stale = a.Dest
				} else if exists(a.Dest) {
					return r, errors.New("a chat appeared in that account while syncing")
				}
				b, cerr := refreshedCard(a.Source, stale, a.Leaf, a.LeafCli)
				if cerr == nil {
					cerr = writeFile(a.Dest, b, 0o600)
				}
				if cerr != nil {
					logf("couldn't write a chat card: %v", cerr)
					r.Failed++
					continue
				}
				if a.Kind == "Update" {
					note("UPDATED", a.Dest, saved(a.Dest), fingerprint(a.Dest))
					r.Updated++
				} else {
					note("ADDED", a.Dest, fingerprint(a.Dest))
					r.Added++
				}
			}
		}
		if back {
			r.ChatsBack++
		}
		if gone {
			r.ChatsDeleted++
		}
	}
	return r, nil
}

type undoResult struct{ Problems, KeptInUse int }

// Reverses exactly what the last sync did, newest change first.
func (c *Core) undo() (r undoResult, err error) {
	if c.running() {
		return r, errRunning
	}
	b, err := os.ReadFile(c.manifest())
	if err != nil {
		return r, errors.New("nothing to undo: no previous sync was found")
	}
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	kept := map[string]bool{}
	for i := len(lines) - 1; i >= 0; i-- {
		p := strings.Split(strings.TrimRight(lines[i], "\r"), "\t")
		if len(p) < 2 {
			continue
		}
		kind, path := p[0], p[1]
		if kind == "JOINED" {
			if len(p) < 7 || !strings.HasPrefix(path, c.Projects) {
				continue
			}
			// Messages sent since continue the joined thread; splitting it
			// again would hide some of them, so it stays joined.
			fi, serr := os.Stat(path)
			if (serr == nil && strconv.FormatInt(fi.Size(), 10) != p[6]) || r.KeptInUse > 0 {
				r.KeptInUse++
				continue
			}
			if e := c.setLink(join{Path: path, Node: p[2], Field: p[3]}, p[5], p[4]); e != nil {
				logf("couldn't split a joined chat back: %v", e)
				r.Problems++
			}
			continue
		}
		rel := strings.TrimPrefix(path, c.Root+string(filepath.Separator))
		if rel == path || !exists(filepath.Join(c.Root, strings.Split(rel, string(filepath.Separator))[0])) {
			continue // not ours, or that account's data was deleted since
		}
		fp := ""
		if kind == "UPDATED" && len(p) >= 4 {
			fp = p[3]
		} else if kind == "ADDED" && len(p) >= 3 {
			fp = p[2]
		}
		// A card that changed after the sync has been used since: leave it.
		if fp != "" && exists(path) && fingerprint(path) != fp {
			r.KeptInUse++
			kept[strings.ToLower(path)] = true
			continue
		}
		var e error
		switch kind {
		case "REMOVED":
			if len(p) >= 3 && !exists(path) && exists(p[2]) {
				e = copyFile(p[2], path)
			}
		case "MARKED", "ADDED":
			if exists(path) {
				e = os.Remove(path)
			}
		case "UNMARKED":
			cardPath := filepath.Join(filepath.Dir(path), "local_"+filepath.Base(path)[8:]+".json")
			if !kept[strings.ToLower(cardPath)] && len(p) >= 3 && !exists(path) && exists(p[2]) {
				e = copyFile(p[2], path)
			}
		case "UPDATED":
			if len(p) >= 3 && exists(p[2]) {
				e = copyFile(p[2], path)
			}
		}
		if e != nil {
			return r, e
		}
	}
	if r.Problems == 0 {
		err = os.Remove(c.manifest())
	}
	return r, err
}

// ---- Names, settings, removed accounts ----

func readJSON(path string, v any) bool {
	b, err := os.ReadFile(path)
	return err == nil && json.Unmarshal(bytes.TrimPrefix(b, []byte("\xef\xbb\xbf")), v) == nil
}
func writeJSON(path string, v any) error {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	return writeFile(path, b, 0o600)
}

func (c *Core) names() map[string]string {
	m := map[string]string{}
	readJSON(c.namesPath(), &m)
	if m == nil {
		m = map[string]string{}
	}
	return m
}

func (c *Core) rename(id, name string) error {
	m := c.names()
	if name = strings.TrimSpace(name); name == "" {
		delete(m, id)
	} else {
		m[id] = name
	}
	return writeJSON(c.namesPath(), m)
}

// An account's avatar: a colour, and an icon ("" for the first letter of its name).
type look struct{ Color, Icon string }

var lookColors = []string{"orange", "blue", "green", "purple", "pink", "gray"}
var lookIcons = []string{"", "person", "work", "home", "school", "code", "star", "heart"}

func oneOf(s string, all []string) bool {
	for _, x := range all {
		if x == s {
			return true
		}
	}
	return false
}

func (c *Core) looksPath() string { return filepath.Join(c.Store, "looks.json") }

func (c *Core) readLooks() map[string]look {
	m, out := map[string]look{}, map[string]look{}
	readJSON(c.looksPath(), &m)
	for id, l := range m {
		if !oneOf(l.Color, lookColors) {
			continue
		}
		if !oneOf(l.Icon, lookIcons) {
			l.Icon = ""
		}
		out[id] = l
	}
	return out
}

// Everyone's avatar. An account without one gets a random colour that no other
// account has, while there are some, and keeps it.
func (c *Core) looks(ids []string) map[string]look {
	c.looksMu.Lock()
	defer c.looksMu.Unlock()
	m, added := c.readLooks(), false
	for _, id := range ids {
		if _, ok := m[id]; ok {
			continue
		}
		used, free, all := map[string]bool{}, []string{}, lookColors[:len(lookColors)-1] // gray only when picked
		for _, l := range m {
			used[l.Color] = true
		}
		for _, x := range all {
			if !used[x] {
				free = append(free, x)
			}
		}
		if len(free) == 0 {
			free = all
		}
		m[id], added = look{Color: free[rand.Intn(len(free))]}, true
	}
	if added {
		writeJSON(c.looksPath(), m)
	}
	return m
}

func (c *Core) setLook(id string, l look) error {
	if !accountID.MatchString(id) || !oneOf(l.Color, lookColors) || !oneOf(l.Icon, lookIcons) {
		return errors.New("unexpected color or icon; nothing was changed")
	}
	c.looksMu.Lock()
	defer c.looksMu.Unlock()
	m := c.readLooks()
	m[id] = l
	return writeJSON(c.looksPath(), m)
}

func (c *Core) dropLook(id string) error {
	c.looksMu.Lock()
	defer c.looksMu.Unlock()
	m := c.readLooks()
	if _, ok := m[id]; !ok {
		return nil
	}
	delete(m, id)
	return writeJSON(c.looksPath(), m)
}

type settings struct {
	SwitchSync string // ask, always, never
	LastSync   bool   // what was picked last time it asked
	Theme      string // system (as the Mac), light, dark
}

func (c *Core) settings() settings {
	s := settings{"ask", true, "system"}
	readJSON(filepath.Join(c.Store, "settings.json"), &s)
	if s.SwitchSync != "always" && s.SwitchSync != "never" {
		s.SwitchSync = "ask"
	}
	if s.Theme != "light" && s.Theme != "dark" {
		s.Theme = "system"
	}
	return s
}
func (c *Core) saveSettings(s settings) error {
	return writeJSON(filepath.Join(c.Store, "settings.json"), s)
}

func (c *Core) removedPath() string { return filepath.Join(c.Store, "removed-accounts.json") }

func (c *Core) setRemoved(id string, removed bool) error {
	var ids, out []string
	readJSON(c.removedPath(), &ids)
	for _, x := range ids {
		if !strings.EqualFold(x, id) {
			out = append(out, x)
		}
	}
	if removed {
		out = append(out, id)
	} else if len(out) == len(ids) {
		return nil
	}
	if out == nil {
		out = []string{}
	}
	return writeJSON(c.removedPath(), out)
}

// Removed accounts, minus the one Claude is signed in to (signing in to it
// again brings it back).
func (c *Core) removedAccounts() map[string]bool {
	var ids []string
	readJSON(c.removedPath(), &ids)
	m := map[string]bool{}
	here, _ := c.signedIn()
	for _, x := range ids {
		if strings.EqualFold(x, here) {
			c.setRemoved(x, false)
		} else {
			m[strings.ToLower(x)] = true
		}
	}
	return m
}

func (c *Core) notHere(id string) error {
	if !accountID.MatchString(id) {
		return errors.New("unexpected account id; nothing was changed")
	}
	here, err := c.signedIn()
	if err != nil {
		return err
	}
	if strings.EqualFold(here, id) {
		return errors.New("Claude is signed in to this account. Switch to another one first.")
	}
	return nil
}

func (c *Core) removeAccount(id string, withData bool) error {
	if err := c.notHere(id); err != nil {
		return err
	}
	if err := c.forgetLogin(id); err != nil {
		return err
	}
	if !withData {
		return c.setRemoved(id, true)
	}
	if dir := filepath.Join(c.Root, id); exists(dir) {
		if err := c.trash(dir); err != nil {
			return err
		}
	}
	if err := c.rename(id, ""); err != nil {
		return err
	}
	if err := c.dropLook(id); err != nil {
		return err
	}
	return c.setRemoved(id, false)
}
