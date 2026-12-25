package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const idA, idB = "aaaaaaaa-0000-0000-0000-000000000001", "bbbbbbbb-0000-0000-0000-000000000002"

func put(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}
func text(path string) string { b, _ := os.ReadFile(path); return string(b) }

func world(t *testing.T) *Core {
	d := t.TempDir()
	c := &Core{AppDir: filepath.Join(d, "Claude"), Projects: filepath.Join(d, "projects"), Store: filepath.Join(d, "store"), running: func() bool { return false }}
	c.Root = filepath.Join(c.AppDir, "claude-code-sessions")
	c.trash = os.RemoveAll
	put(t, c.configPath(), `{"theme":"dark","oauth:tokenCache":"A","lastKnownAccountUuid":"`+idA+`","n":1.50}`)
	put(t, filepath.Join(c.AppDir, "Local Storage", "x"), "A")
	put(t, filepath.Join(c.AppDir, "Network", "Cookies"), "A")
	put(t, filepath.Join(c.logins(), idB, "login.json"), `{"oauth:tokenCache":"B","lastKnownAccountUuid":"`+idB+`"}`)
	put(t, filepath.Join(c.logins(), idB, "Local Storage", "x"), "B")
	put(t, filepath.Join(c.logins(), idB, "Network", "Cookies"), "B")
	return c
}

func state(c *Core) string {
	id, _ := c.signedIn()
	return id + text(filepath.Join(c.AppDir, "Local Storage", "x")) + text(filepath.Join(c.AppDir, "Network", "Cookies"))
}

func TestSwitchThereAndBack(t *testing.T) {
	c := world(t)
	before := text(c.configPath())
	if err := c.switchLogin(idB); err != nil || state(c) != idB+"BB" {
		t.Fatal(err, state(c))
	}
	if err := c.switchLogin(idA); err != nil || state(c) != idA+"AA" {
		t.Fatal(err, state(c))
	}
	if after := text(c.configPath()); !strings.Contains(after, `"n":1.50`) || !strings.Contains(after, `"theme":"dark"`) || !strings.Contains(before, "dark") {
		t.Fatal("other settings changed:", after)
	}
}

func TestSwitchThatFailsPutsTheOldSignInBack(t *testing.T) {
	c := world(t)
	bad := filepath.Join(c.logins(), idB, "Network", "Cookies")
	os.Remove(bad)
	os.MkdirAll(filepath.Join(bad, "x"), 0o700) // can't be copied as a file
	err := c.switchLogin(idB)
	if err == nil || !strings.Contains(err.Error(), "same account as before") || state(c) != idA+"AA" {
		t.Fatal(err, state(c))
	}
}

func TestNothingChangesWhenItCantBeSaved(t *testing.T) {
	for name, cfg := range map[string]string{"broken settings": `{"oauth:tokenCache":`, "unknown account": `{"oauth:tokenCache":"A"}`} {
		c := world(t)
		put(t, c.configPath(), cfg)
		if err := c.switchLogin(idB); err == nil || text(c.configPath()) != cfg || text(filepath.Join(c.AppDir, "Local Storage", "x")) != "A" {
			t.Fatal(name, err)
		}
	}
	c := world(t)
	put(t, filepath.Join(c.logins(), idB, "login.json"), `{}`)
	if err := c.switchLogin(idB); err == nil || state(c) != idA+"AA" {
		t.Fatal("incomplete sign-in", err)
	}
	c = world(t)
	c.running = func() bool { return true }
	if err := c.switchLogin(idB); err == nil || state(c) != idA+"AA" {
		t.Fatal("Claude open", err)
	}
	if _, err := c.runPlan([]entry{{}}); err == nil {
		t.Fatal("synced while Claude was open")
	}
}

func TestInterruptedSaveIsRepaired(t *testing.T) {
	c := world(t)
	os.Rename(filepath.Join(c.logins(), idB), filepath.Join(c.logins(), idB+".old"))
	put(t, filepath.Join(c.logins(), idA+".saving", "login.json"), "{}")
	c.repairLogins()
	if s := c.savedLogins(); !s[idB] || len(s) != 1 {
		t.Fatal(s)
	}
}

func TestRemoveRefusesTheAccountInUse(t *testing.T) {
	c := world(t)
	put(t, filepath.Join(c.Root, idA, "o", "local_1.json"), "{}")
	if c.removeAccount(idA, true) == nil || !exists(filepath.Join(c.Root, idA)) {
		t.Fatal("removed the signed-in account")
	}
	if c.removeAccount("../x", true) == nil {
		t.Fatal("accepted a path as an account")
	}
}

func TestFindRoot(t *testing.T) {
	d := t.TempDir()
	if findRoot(d) != "" {
		t.Fatal("found something in an empty folder")
	}
	put(t, filepath.Join(d, "Claude", "config.json"), "{}")
	want := filepath.Join(d, "Claude", "claude-code-sessions")
	if got := findRoot(d); got != want { // signed in, no Code chats yet
		t.Fatal(got)
	}
	put(t, filepath.Join(d, "Claude", "claude-code-sessions_backup_1", "claude-code-sessions", "x"), "")
	put(t, filepath.Join(d, "Claude", "claude-code-sessions", "a", "x"), "")
	old := time.Now().Add(-time.Hour)
	filepath.Walk(want, func(p string, _ os.FileInfo, _ error) error { return os.Chtimes(p, old, old) })
	if got := findRoot(d); got != want {
		t.Fatal(got)
	}
}

func TestOnlyThisWindowCanAsk(t *testing.T) {
	s := &server{c: world(t), clients: map[chan event]bool{}}
	h := s.handler("secret", "127.0.0.1:5")
	for _, x := range []struct {
		host, path string
		want       int
	}{{"127.0.0.1:5", "/secret/state", 200}, {"evil.example", "/secret/state", 403}, {"127.0.0.1:5", "/state", 404}, {"127.0.0.1:5", "/wrong/state", 404}} {
		r := httptest.NewRequest(http.MethodGet, x.path, nil)
		r.Host = x.host
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != x.want {
			t.Errorf("%s%s: %d, want %d", x.host, x.path, w.Code, x.want)
		}
	}
	if r := s.report(); strings.Contains(r, idA) || strings.Contains(r, `"A"`) {
		t.Error("the report holds private details:\n", r)
	}
}

func TestTheProjectsFolder(t *testing.T) {
	was := homeDir
	defer func() { homeDir = was }()
	homeDir = "/Users/ann"
	c := world(t)
	for n, x := range []struct{ card, want string }{
		{`"cwd":"/Users/ann/shop/.claude/worktrees/odd","originCwd":"/Users/ann/shop"`, "~/shop"},
		{`"cwd":"/Volumes/Work/app"`, "/Volumes/Work/app"}, {`"cwd":"/Users/anna/app"`, "/Users/anna/app"}, {`"cwd":"/Users/ann"`, "~"}, {`"n":1`, ""},
	} {
		os.RemoveAll(c.Root)
		put(t, filepath.Join(c.Root, idA, "o", "local_1.json"), `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":5,`+x.card+`}`)
		accts, err := c.accounts()
		if err != nil {
			t.Fatal(err)
		}
		rows, err := c.overview(accts)
		if err != nil || len(rows) != 1 || rows[0].Folder != x.want {
			t.Errorf("%d: %v %+v, want %q", n, err, rows, x.want)
		}
	}
}

func TestNewAccountsWithoutAFolderGetEveryChat(t *testing.T) {
	c := world(t)
	const orgA, orgB = "0a000000-0000-0000-0000-00000000000a", "0b000000-0000-0000-0000-00000000000b"
	put(t, c.configPath(), `{"oauth:tokenCache":"A","lastKnownAccountUuid":"`+idA+`","lastActiveOrgUuid":"`+orgA+`"}`)
	put(t, filepath.Join(c.logins(), idB, "login.json"), `{"oauth:tokenCache":"B","lastKnownAccountUuid":"`+idB+`","lastActiveOrgUuid":"`+orgB+`"}`)
	card := `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":5}`
	put(t, filepath.Join(c.Root, idA, orgA, "local_1.json"), card)
	put(t, filepath.Join(c.Projects, "p", "x.jsonl"), "")
	sync := func() syncResult {
		c.indexTranscripts()
		accts, err := c.accounts()
		if err != nil || len(accts) != 2 {
			t.Fatal(err, len(accts))
		}
		rows, err := c.overview(accts)
		if err != nil || len(rows) != 1 {
			t.Fatal(err, rows)
		}
		plan, _, err := c.plan(accts, accts, nil)
		if err != nil {
			t.Fatal(err)
		}
		r, err := c.runPlan(plan)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	dest := filepath.Join(c.Root, idB, orgB, "local_1.json")
	if r := sync(); r.Added != 1 || text(dest) != card {
		t.Fatal(r, text(dest))
	}
	if r := sync(); r.Added+r.Updated != 0 {
		t.Fatal("second sync changed something", r)
	}
	if r, err := c.undo(); err != nil || r.Problems != 0 || exists(dest) {
		t.Fatal(r, err)
	}
	// A chat goes to the organization the account has open, not another one.
	put(t, filepath.Join(c.Root, idB, orgA, "keep"), "")
	if r := sync(); r.Added != 1 || !exists(dest) {
		t.Fatal(r)
	}
	// Removed accounts stay out.
	if err := c.setRemoved(idB, true); err != nil {
		t.Fatal(err)
	}
	if accts, _ := c.accounts(); len(accts) != 1 {
		t.Fatal(len(accts))
	}
}

func TestChatsInAWorkspaceThatIsNotOpen(t *testing.T) {
	c := world(t)
	const orgA, open, other = "0a000000-0000-0000-0000-00000000000a", "0b000000-0000-0000-0000-00000000000b", "0c000000-0000-0000-0000-00000000000c"
	put(t, c.configPath(), `{"oauth:tokenCache":"A","lastKnownAccountUuid":"`+idA+`","lastActiveOrgUuid":"`+orgA+`"}`)
	card := `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":5}`
	put(t, filepath.Join(c.Root, idA, orgA, "local_1.json"), card)
	put(t, filepath.Join(c.Root, idB, other, "local_1.json"), card) // where an earlier version put it
	put(t, filepath.Join(c.Projects, "p", "x.jsonl"), "")
	// No saved sign-in for B: only Claude's log says what it opened.
	c.ClaudeLog = filepath.Join(c.Store, "main.log")
	put(t, c.ClaudeLog, "x [info] [LocalSessionManager] Initialization succeeded \u2014 accountId="+idB+", orgId="+other+", existingSessions=0\n"+
		"x [info] [LocalSessionManager] Initialization succeeded \u2014 accountId="+idB+", orgId="+open+", existingSessions=0\n")
	look := func() ([]*account, string) {
		c.indexTranscripts()
		accts, err := c.accounts()
		if err != nil {
			t.Fatal(err)
		}
		rows, err := c.overview(accts)
		if err != nil || len(rows) != 1 {
			t.Fatal(err, rows)
		}
		return accts, rows[0].Status[idB]
	}
	accts, st := look()
	if st != "missing" {
		t.Fatal("a chat Claude doesn't list was called", st)
	}
	plan, _, err := c.plan(accts, accts, nil)
	if err != nil {
		t.Fatal(err)
	}
	if r, err := c.runPlan(plan); err != nil || r.Added != 1 || r.Updated != 0 {
		t.Fatal(r, err)
	}
	if text(filepath.Join(c.Root, idB, open, "local_1.json")) != card || text(filepath.Join(c.Root, idB, other, "local_1.json")) != card {
		t.Fatal("wrong place, or the other workspace changed")
	}
	if accts, st = look(); st != "ok" {
		t.Fatal(st)
	}
	if plan, _, _ = c.plan(accts, accts, nil); len(plan) != 0 {
		t.Fatal("still something to do", plan)
	}
	// Deleted here: Claude's log still names it, but it doesn't come back.
	if err := c.removeAccount(idB, true); err != nil {
		t.Fatal(err)
	}
	if accts, _ = look(); len(accts) != 1 {
		t.Fatal("a deleted account came back")
	}
}

// A chat deleted in one account still reaches the others, with its newest
// messages, and stays out of the one that deleted it.
func TestDeletedInOneAccountStillSyncsToTheOthers(t *testing.T) {
	const idC, idD = "cccccccc-0000-0000-0000-000000000003", "dddddddd-0000-0000-0000-000000000004"
	const org = "0a000000-0000-0000-0000-00000000000a"
	c := world(t)
	put(t, filepath.Join(c.Projects, "p", "x.jsonl"), `{"uuid":"m1","parentUuid":null,"type":"user","timestamp":"2026-01-01T00:00:01Z"}
{"uuid":"m2","parentUuid":"m1","type":"assistant","timestamp":"2026-01-01T00:00:02Z"}
{"uuid":"m3","parentUuid":"m2","type":"assistant","timestamp":"2026-01-01T00:00:03Z"}
`)
	card := func(leaf, at string) string {
		return `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":` + at + `,"lastAssistantUuid":"` + leaf + `","lastAssistantCliSessionId":"x"}`
	}
	file := func(id string) string { return filepath.Join(c.Root, id, org, "local_1.json") }
	put(t, file(idA), card("m3", "9"))                                    // newest
	put(t, file(idB), card("m2", "5"))                                    // behind
	put(t, filepath.Join(c.Root, idC, org, "local_9.json"), "{}")         // doesn't have it
	put(t, filepath.Join(c.Root, idD, org, "deleted_1"), "1767225700000") // deleted it
	look := func() (map[string]string, []entry, int) {
		c.indexTranscripts()
		accts, err := c.accounts()
		if err != nil || len(accts) != 4 {
			t.Fatal(err, len(accts))
		}
		rows, err := c.overview(accts)
		if err != nil {
			t.Fatal(err)
		}
		plan, held, err := c.plan(accts, accts, nil)
		if err != nil {
			t.Fatal(err)
		}
		for _, r := range rows {
			if r.Key == "local_1" {
				return r.Status, plan, held
			}
		}
		t.Fatal("not listed", rows)
		return nil, nil, 0
	}
	st, plan, held := look()
	if st[idA] != "ok" || st[idB] != "behind" || st[idC] != "missing" || st[idD] != "deleted" || held != 1 {
		t.Fatal(st, held)
	}
	if r, err := c.runPlan(plan); err != nil || r.Failed != 0 {
		t.Fatal(r, err)
	}
	if !strings.Contains(text(file(idB)), `"m3"`) || !strings.Contains(text(file(idC)), `"m3"`) || exists(file(idD)) {
		t.Fatal("B:", text(file(idB)), "C:", text(file(idC)), "D:", exists(file(idD)))
	}
	if st, plan, _ = look(); st[idB] != "ok" || st[idC] != "ok" || st[idD] != "deleted" || len(plan) != 0 {
		t.Fatal(st, plan)
	}
}

// A dismissed chat is kept up to date where it is, and only goes to another
// account when it's copied there or brought back.
func TestDismissedChatStaysWhereItIs(t *testing.T) {
	const idC = "cccccccc-0000-0000-0000-000000000003"
	const org = "0a000000-0000-0000-0000-00000000000a"
	c := world(t)
	put(t, filepath.Join(c.Projects, "p", "x.jsonl"), `{"uuid":"m1","parentUuid":null,"type":"user","timestamp":"2026-01-01T00:00:01Z"}
{"uuid":"m2","parentUuid":"m1","type":"assistant","timestamp":"2026-01-01T00:00:02Z"}
{"uuid":"m3","parentUuid":"m2","type":"assistant","timestamp":"2026-01-01T00:00:03Z"}
`)
	card := func(leaf, at string) string {
		return `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":` + at + `,"lastAssistantUuid":"` + leaf + `","lastAssistantCliSessionId":"x"}`
	}
	file := func(id string) string { return filepath.Join(c.Root, id, org, "local_1.json") }
	mark := filepath.Join(c.Root, idC, org, "deleted_1")
	const idD = "dddddddd-0000-0000-0000-000000000004"
	put(t, file(idA), card("m3", "9"))                            // newest
	put(t, file(idB), card("m2", "5"))                            // behind
	put(t, mark, "1767225700000")                                 // deleted it
	put(t, filepath.Join(c.Root, idD, org, "local_9.json"), "{}") // never had it
	s := &server{c: c, clients: map[chan event]bool{}}
	run := func(from, to string, decide map[string]string) syncResult {
		t.Helper()
		var keys []string
		if decide != nil {
			keys = []string{"local_1"}
		}
		r, err := s.sync(from, to, keys, decide)
		if err != nil || r.Failed != 0 {
			t.Fatal(r, err)
		}
		return r
	}
	at := func() string {
		out := ""
		for _, id := range []string{idA, idB, idC, idD} {
			if exists(file(id)) {
				out += id[:1]
			}
		}
		return out
	}
	if _, err := s.do("dismiss", request{Keys: []string{"local_1"}}); err != nil || !c.dismissed()["local_1"] {
		t.Fatal(err, c.dismissed())
	}
	accts, _ := c.accounts()
	rows, err := c.overview(accts)
	if err != nil || len(rows) == 0 || !rows[0].Dismissed || rows[0].Status[idC] != "deleted" || rows[0].Status[idD] != "missing" {
		t.Fatal(rows, err)
	}
	if r := run("", "", nil); r.Held != 0 || r.Updated != 1 || r.Added != 0 || at() != "ab" || !strings.Contains(text(file(idB)), `"m3"`) {
		t.Fatal(r, at(), text(file(idB)))
	}
	if r := run(idA, idC, map[string]string{"local_1": "copy"}); r.Added != 1 || r.ChatsBack != 0 || at() != "abc" || exists(mark) || !c.dismissed()["local_1"] {
		t.Fatal(r, at(), exists(mark))
	}
	os.Remove(file(idC))
	put(t, mark, "1767225900000") // deleted there again
	if r := run("", "", nil); r.Held != 0 || at() != "ab" {
		t.Fatal(r, at())
	}
	if r := run("", "", map[string]string{"local_1": "restore"}); r.ChatsBack != 1 || at() != "abcd" || len(c.dismissed()) != 0 {
		t.Fatal(r, at(), c.dismissed())
	}
}

// Deleting a chat the signed-in account doesn't have works while Claude is
// open; one it does have waits until Claude is closed.
func TestDeleteWhileClaudeIsOpen(t *testing.T) {
	const org = "0a000000-0000-0000-0000-00000000000a"
	for _, has := range []bool{false, true} {
		c := world(t) // signed in to A
		c.running = func() bool { return true }
		file := func(id string) string { return filepath.Join(c.Root, id, org, "local_1.json") }
		card := `{"sessionId":"local_1","cliSessionId":"x","title":"T","lastActivityAt":5}`
		put(t, file(idB), card)
		put(t, filepath.Join(c.Root, idA, org, "local_9.json"), `{"sessionId":"local_9","cliSessionId":"y","title":"Other"}`)
		put(t, filepath.Join(c.Root, idA, org, "deleted_1"), "1767225700000")
		if has {
			put(t, file(idA), card)
		}
		s := &server{c: c}
		q := request{Keys: []string{"local_1"}, Decide: map[string]string{"local_1": "delete"}}
		if s.deletesElsewhere(q) == has || s.deletesElsewhere(request{}) || s.deletesElsewhere(request{Keys: q.Keys, Decide: map[string]string{"local_1": "restore"}}) {
			t.Fatal("wrong choice about closing Claude", has)
		}
		c.indexTranscripts()
		accts, err := c.accounts()
		if err != nil {
			t.Fatal(err)
		}
		plan, _, err := c.plan(accts, accts, q.Decide)
		if err != nil {
			t.Fatal(err)
		}
		var some []entry
		for _, e := range plan {
			if e.Key == "local_1" {
				some = append(some, e)
			}
		}
		r, err := c.runPlan(some)
		if has {
			if err == nil || !exists(file(idA)) || !exists(file(idB)) {
				t.Fatal("changed the open account's chats", err)
			}
			continue
		}
		if err != nil || r.ChatsDeleted != 1 || exists(file(idB)) {
			t.Fatal(r, err)
		}
		if b, _ := filepath.Glob(filepath.Join(c.AppDir, "claude-code-sessions_backup_*", "*")); len(b) != 1 || filepath.Base(b[0]) != idB {
			t.Fatal("backup should hold only the account that changed:", b)
		}
		c.running = func() bool { return false }
		if _, err := c.undo(); err != nil || text(file(idB)) != card {
			t.Fatal("undo", err)
		}
	}
}

func TestAvatars(t *testing.T) {
	c := world(t)
	ids := []string{idA, idB, "cccccccc-0000-0000-0000-000000000003", "dddddddd-0000-0000-0000-000000000004", "eeeeeeee-0000-0000-0000-000000000005"}
	first, seen := c.looks(ids), map[string]bool{}
	for _, id := range ids {
		if l := first[id]; l.Color == "gray" || l.Icon != "" || seen[l.Color] {
			t.Fatal("colors should differ, and never be gray by themselves:", first)
		}
		seen[first[id].Color] = true
	}
	if again := c.looks(ids); again[idA] != first[idA] || again[idB] != first[idB] {
		t.Fatal("the colors changed by themselves")
	}
	if l := c.looks(append(ids, "ffffffff-0000-0000-0000-000000000006"))["ffffffff-0000-0000-0000-000000000006"]; !oneOf(l.Color, lookColors) || l.Color == "gray" || seen[l.Color] {
		t.Fatal("a sixth account should get another color:", l)
	}
	for _, x := range lookColors {
		if !strings.Contains(string(page), "\n."+x+"{--soft:") {
			t.Fatal("the page can't show", x)
		}
	}
	for _, x := range lookIcons[1:] {
		if !strings.Contains(string(page), " "+x+": '<") {
			t.Fatal("the page can't draw", x)
		}
	}
	if err := c.setLook(idB, look{"gray", "star"}); err != nil || c.looks(ids)[idB] != (look{"gray", "star"}) || c.looks(ids)[idA] != first[idA] {
		t.Fatal(err, c.looks(ids))
	}
	for _, l := range []look{{"beige", ""}, {"blue", "<b>"}} {
		if c.setLook(idB, l) == nil {
			t.Fatal("accepted", l)
		}
	}
	if err := c.removeAccount(idB, true); err != nil {
		t.Fatal(err)
	}
	if _, ok := c.readLooks()[idB]; ok || len(c.readLooks()) != 5 {
		t.Fatal("removing an account and its chats should drop its avatar only")
	}
	// A damaged file: everyone just gets a new color.
	put(t, c.looksPath(), `{"`+idA+`":{"Color":"url(x)","Icon":"x"}}`)
	if l := c.looks(ids)[idA]; !oneOf(l.Color, lookColors) || l.Icon != "" {
		t.Fatal(l)
	}
}
