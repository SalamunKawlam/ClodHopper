package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const (
	idC  = "cccccccc-0000-0000-0000-000000000003"
	orgX = "0a000000-0000-0000-0000-00000000000a"
)

// Three accounts: a chat that's split between A and B, one only A has (B deleted
// it), and one only C has.
func chatWorld(t *testing.T) *Core {
	c := world(t)
	id := func(n int) string { return fmt.Sprintf("%08d-0000-0000-0000-000000000000", n) }
	msg := func(parent, typ, uuid string) string {
		if parent != "null" {
			parent = `"` + parent + `"`
		}
		return `{"parentUuid":` + parent + `,"type":"` + typ + `","uuid":"` + uuid + "\"}\n"
	}
	put(t, filepath.Join(c.Projects, "p", "c1.jsonl"), msg("null", "user", id(1))+msg(id(1), "assistant", id(2))+
		msg(id(2), "user", id(3))+msg(id(3), "assistant", id(4))+msg(id(2), "user", id(5))+msg(id(5), "assistant", id(6)))
	put(t, filepath.Join(c.Projects, "p", "c2.jsonl"), msg("null", "user", id(7)))
	put(t, filepath.Join(c.Projects, "p", "c3.jsonl"), msg("null", "user", id(8)))
	card := func(acct, sid, cli, leaf, at string) {
		put(t, cardOf(c, acct, sid), `{"sessionId":"local_`+sid+`","cliSessionId":"`+cli+`","lastAssistantUuid":"`+leaf+`","title":"T","lastActivityAt":`+at+`,"isStarred":true}`)
	}
	card(idA, "s1", "c1", id(4), "1700000000000")
	card(idB, "s1", "c1", id(6), "1700000100000")
	card(idA, "s2", "c2", id(7), "1700000200000")
	card(idC, "s3", "c3", id(8), "1700000300000")
	put(t, filepath.Join(c.Root, idB, orgX, "deleted_s2"), fmt.Sprint(time.Now().UnixMilli()))
	return c
}

func cardOf(c *Core, acct, sid string) string {
	return filepath.Join(c.Root, acct, orgX, "local_"+sid+".json")
}

// Everything a sync may change, as one text.
func snap(c *Core) string {
	var b strings.Builder
	for _, dir := range []string{c.Root, c.Projects} {
		filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
			if err == nil && !d.IsDir() {
				fmt.Fprintln(&b, strings.TrimPrefix(p, dir), text(p))
			}
			return nil
		})
	}
	return b.String()
}

func planFor(t *testing.T, c *Core, decided map[string]string) []entry {
	t.Helper()
	c.indexTranscripts()
	accts, err := c.accounts()
	if err != nil {
		t.Fatal(err)
	}
	plan, _, err := c.plan(accts, accts, decided)
	if err != nil {
		t.Fatal(err)
	}
	return plan
}

// Joins a chat, updates cards, adds some, brings one chat back and deletes one.
var everything = map[string]string{"local_s2": "restore", "local_s3": "delete"}

func mustSync(t *testing.T, c *Core) syncResult {
	t.Helper()
	r, err := c.runPlan(planFor(t, c, everything))
	if err != nil || r.Failed != 0 {
		t.Fatal(r, err)
	}
	return r
}

func mustUndo(t *testing.T, c *Core) {
	t.Helper()
	if r, err := c.undo(); err != nil || r != (undoResult{}) || c.canUndo() {
		t.Fatal(r, err, c.canUndo())
	}
}

// From step n on nothing reaches the disk any more: what's there then is what a
// Mac that turned off at that moment has. Returns how many steps fn took.
func dieAt(n int, fn func()) int {
	taken := 0
	step = func() error {
		if taken++; n > 0 && taken >= n {
			return errors.New("the Mac is off")
		}
		return nil
	}
	defer func() { step = func() error { return nil } }()
	fn()
	return taken
}

func TestCutShortAnywhereCanBeUndone(t *testing.T) {
	c := chatWorld(t)
	before := snap(c)
	steps := dieAt(0, func() {
		if r := mustSync(t, c); r.Joined != 1 || r.Updated < 1 || r.Added < 3 || r.ChatsBack != 1 || r.ChatsDeleted != 1 {
			t.Fatal("not every kind of change was made", r)
		}
	})
	undoSteps := dieAt(0, func() { mustUndo(t, c) })
	if snap(c) != before || steps < 12 || undoSteps < 8 {
		t.Fatal("undo didn't put everything back", steps, undoSteps)
	}
	for n := 1; n <= steps; n++ {
		c := chatWorld(t)
		before, plan := snap(c), planFor(t, c, everything)
		dieAt(n, func() { c.runPlan(plan) })
		if c.canUndo() {
			mustUndo(t, c)
		}
		if snap(c) != before {
			t.Errorf("sync cut short at step %d of %d: undo didn't put everything back", n, steps)
		}
	}
	for n := 1; n <= undoSteps; n++ {
		c := chatWorld(t)
		before := snap(c)
		mustSync(t, c)
		dieAt(n, func() { c.undo() })
		if c.canUndo() {
			mustUndo(t, c)
		}
		if snap(c) != before {
			t.Errorf("undo cut short at step %d of %d: a second one didn't finish it", n, undoSteps)
		}
	}
}

func TestASyncThatDidNothingKeepsTheUndoBefore(t *testing.T) {
	c := chatWorld(t)
	before := snap(c)
	mustSync(t, c)
	first := text(c.manifest())
	put(t, filepath.Join(c.Projects, "p", "c4.jsonl"), "")
	put(t, cardOf(c, idA, "s4"), `{"sessionId":"local_s4","cliSessionId":"c4","title":"Later"}`)
	for _, id := range []string{idB, idC} {
		put(t, filepath.Join(cardOf(c, id, "s4")+tmpEnd, "x"), "") // a folder in the way: can't be written
	}
	if r, err := c.runPlan(planFor(t, c, nil)); err != nil || r.Failed == 0 || r.Added != 0 {
		t.Fatal(r, err)
	}
	if text(c.manifest()) != first || exists(c.manifest()+".prev") {
		t.Fatal("the record of the sync before is gone")
	}
	os.Remove(cardOf(c, idA, "s4"))
	os.Remove(filepath.Join(c.Projects, "p", "c4.jsonl"))
	for _, id := range []string{idB, idC} {
		os.RemoveAll(cardOf(c, id, "s4") + tmpEnd)
	}
	if mustUndo(t, c); snap(c) != before {
		t.Fatal("undo didn't put everything back")
	}
}

func TestOneChatThatFailsDoesNotStopTheOthers(t *testing.T) {
	c := chatWorld(t)
	put(t, filepath.Join(cardOf(c, idC, "s2")+tmpEnd, "x"), "")
	put(t, cardOf(c, idA, "s9")+tmpEnd, "half") // left by a sync that was cut short
	r, err := c.runPlan(planFor(t, c, nil))
	if err != nil || r.Failed != 1 || !exists(cardOf(c, idC, "s1")) || !exists(cardOf(c, idA, "s3")) || exists(cardOf(c, idA, "s9")+tmpEnd) {
		t.Fatal(r, err)
	}
}

func TestTheBackupUndoNeedsStays(t *testing.T) {
	c := chatWorld(t)
	before := snap(c)
	for i := 0; i < 12; i++ { // made while the clock was wrong
		put(t, filepath.Join(c.AppDir, fmt.Sprintf("claude-code-sessions_backup_20990101_0000%02d", i), "x"), "")
	}
	mustSync(t, c)
	if b, _ := filepath.Glob(filepath.Join(c.AppDir, "claude-code-sessions_backup_*")); len(b) != 10 {
		t.Fatal("should keep 10 backups, kept", len(b))
	}
	if mustUndo(t, c); snap(c) != before {
		t.Fatal("undo didn't put everything back")
	}
	// Part of it gone: say so, keep the chat whole, and finish once it's there again.
	mustSync(t, c)
	b, _ := filepath.Glob(filepath.Join(c.AppDir, "claude-code-sessions_backup_*", idA, orgX, "local_s1.json"))
	if len(b) != 1 {
		t.Fatal(b)
	}
	one, chat := text(b[0]), text(filepath.Join(c.Projects, "p", "c1.jsonl"))
	os.Remove(b[0])
	if r, err := c.undo(); err != nil || r.Failed != 1 || !c.canUndo() || text(filepath.Join(c.Projects, "p", "c1.jsonl")) != chat {
		t.Fatal(r, err)
	}
	put(t, b[0], one)
	if mustUndo(t, c); snap(c) != before {
		t.Fatal("the second undo didn't finish the first")
	}
}

func TestUndoWhenThingsChangedSince(t *testing.T) {
	for name, change := range map[string]func(c *Core){
		"conversation deleted": func(c *Core) { os.Remove(filepath.Join(c.Projects, "p", "c1.jsonl")) },
		"card deleted":         func(c *Core) { os.Remove(cardOf(c, idB, "s1")) },
		"last line cut off": func(c *Core) {
			os.WriteFile(c.manifest(), []byte(text(c.manifest())+"UPDATED\t"+cardOf(c, idA, "s")), 0o600)
		},
	} {
		c := chatWorld(t)
		before := snap(c)
		mustSync(t, c)
		change(c)
		mustUndo(t, c)
		if name == "last line cut off" && snap(c) != before {
			t.Error(name, "not everything is back")
		}
		if name == "card deleted" && exists(cardOf(c, idB, "s1")) {
			t.Error(name, "it came back")
		}
	}
	// The chat was used since: it stays joined and its cards stay as they are.
	c := chatWorld(t)
	mustSync(t, c)
	chat := filepath.Join(c.Projects, "p", "c1.jsonl")
	put(t, chat, text(chat)+"{}\n")
	now := text(chat)
	if r, err := c.undo(); err != nil || r.KeptInUse != 1 || r.Failed+r.Problems != 0 || text(chat) != now {
		t.Fatal(r, err)
	}
}

func TestADamagedCardIsReplaced(t *testing.T) {
	c := chatWorld(t)
	put(t, cardOf(c, idC, "s2"), "")
	before := snap(c)
	old := time.Date(2020, 1, 2, 0, 0, 0, 0, time.UTC)
	os.Chtimes(filepath.Join(c.Root, idC, orgX), old, old)
	if r, err := c.runPlan(planFor(t, c, nil)); err != nil || r.Failed != 0 || text(cardOf(c, idC, "s2")) != text(cardOf(c, idA, "s2")) {
		t.Fatal(r, err)
	}
	if fi, err := os.Stat(filepath.Join(c.Root, idC, orgX)); err != nil || !fi.ModTime().Equal(old) {
		t.Fatal("the folder's date changed, so another workspace may count as the last one used", err)
	}
	if mustUndo(t, c); snap(c) != before {
		t.Fatal("undo didn't put everything back")
	}
}

func TestSwitchCutShortLosesNothing(t *testing.T) {
	steps := dieAt(0, func() {
		c := world(t)
		if err := c.removeActiveLogin(); err != nil {
			t.Fatal(err)
		}
	})
	if steps < 4 {
		t.Fatal(steps)
	}
	for n := 1; n <= steps; n++ {
		c := world(t)
		dieAt(n, func() { c.switchLogin("") })
		c.repairLogins()
		if err := c.switchLogin(idB); err != nil || state(c) != idB+"BB" {
			t.Errorf("step %d: %v %s", n, err, state(c))
		}
		if err := c.switchLogin(idA); err != nil || state(c) != idA+"AA" {
			t.Errorf("step %d, and back: %v %s", n, err, state(c))
		}
	}
}

// What an earlier version left when it was cut short: signed in, but files missing.
func TestMissingSignInFilesComeFromTheSavedCopy(t *testing.T) {
	c := world(t)
	put(t, filepath.Join(c.AppDir, "Network", "Cookies-journal"), "J")
	if _, err := c.saveLogin(); err != nil {
		t.Fatal(err)
	}
	os.RemoveAll(filepath.Join(c.AppDir, "Local Storage"))
	os.Remove(filepath.Join(c.AppDir, "Network", "Cookies"))
	put(t, filepath.Join(c.AppDir, "Network", "Cookies-journal"), "other")
	c.switchLogin(idB)
	if err := c.switchLogin(idA); err != nil || state(c) != idA+"AA" || text(filepath.Join(c.AppDir, "Network", "Cookies-journal")) != "J" {
		t.Fatal(err, state(c))
	}
	// Newer cookies never get an older journal.
	put(t, filepath.Join(c.AppDir, "Network", "Cookies"), "n")
	os.Remove(filepath.Join(c.AppDir, "Network", "Cookies-journal"))
	c.switchLogin(idB)
	if err := c.switchLogin(idA); err != nil || state(c) != idA+"An" || exists(filepath.Join(c.AppDir, "Network", "Cookies-journal")) {
		t.Fatal(err, state(c))
	}
}

func TestEmptySettingsCountAsSignedOut(t *testing.T) {
	for _, s := range []string{"", " \n", "null"} {
		c := world(t)
		put(t, c.configPath(), s)
		if err := c.switchLogin(idB); err != nil || state(c) != idB+"BB" {
			t.Errorf("%q: %v %s", s, err, state(c))
		}
	}
}

func TestReportsHideNames(t *testing.T) {
	homeDir = "/Users/jane"
	defer func() { homeDir = "" }()
	got := hideHome("open /Users/jane/.claude/projects/-Users-jane-Secret-Plan/x.jsonl: no such file")
	if want := "open ~/.claude/projects/<project>/x.jsonl: no such file"; got != want {
		t.Fatal(got)
	}
}
