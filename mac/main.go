package main

// ClodHopper for Mac: switch Claude between accounts without signing out,
// and keep their Code-tab chats the same. Unofficial; not made by Anthropic.
//
// The window is a web page served only to this Mac (127.0.0.1, behind a random
// address), so everything outside platform_darwin.go can be tested anywhere.

import (
	"crypto/rand"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"
)

const version = "1.6.0"

//go:embed ui.html
var page []byte

//go:embed fonts/hanken-grotesk.woff2
var font []byte

var (
	logMu   sync.Mutex
	logPath string
	homeDir string
)

// This app's log. No sign-in data ever goes in it.
func logf(f string, a ...any) {
	logMu.Lock()
	defer logMu.Unlock()
	if logPath == "" {
		return
	}
	if fi, err := os.Stat(logPath); err == nil && fi.Size() > 256<<10 {
		os.Rename(logPath, logPath+".1")
	}
	if w, err := os.OpenFile(logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600); err == nil {
		fmt.Fprintf(w, "%s %s\n", time.Now().Format("2006-01-02 15:04:05"), anyID.ReplaceAllString(hideHome(fmt.Sprintf(f, a...)), "<id>"))
		w.Close()
	}
}

var anyID = regexp.MustCompile(`[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}`)

// The folder of a project's conversations is named after the project's own
// folder, so it holds this person's name too.
var projectName = regexp.MustCompile(`([/\\]projects[/\\])[^/\\:]+`)

func hideHome(s string) string {
	if homeDir != "" {
		s = strings.ReplaceAll(s, homeDir, "~")
	}
	return projectName.ReplaceAllString(s, "${1}<project>")
}

type event struct {
	Progress string `json:"progress,omitempty"`
	Changed  bool   `json:"changed,omitempty"` // Claude opened, closed or signed in
}

type server struct {
	c        *Core
	work     sync.Mutex // one change or check at a time
	mu       sync.Mutex
	clients  map[chan event]bool
	seen     bool
	lastGone time.Time
	busy     int
	here     string    // last known signed-in account
	view     string    // the page is in "front", "behind" another window, or "hidden"
	turned   chan bool // told when view changes
	leave    chan bool // told when Quit is chosen in the page's menu
}

func (s *server) send(e event) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for ch := range s.clients {
		select {
		case ch <- e:
		default:
		}
	}
}
func (s *server) say(t string) { s.send(event{Progress: t}) }

func (s *server) signedIn() string {
	id, err := s.c.signedIn()
	s.mu.Lock()
	defer s.mu.Unlock()
	if err == nil { // else Claude is writing its settings right now: keep what was known
		s.here = id
	}
	return s.here
}

type stateReply struct {
	Version  string            `json:"version"`
	Found    bool              `json:"found"`
	Running  bool              `json:"running"`
	SignedIn string            `json:"signedIn"`
	Accounts []string          `json:"accounts"`
	Saved    map[string]bool   `json:"saved"`
	Names    map[string]string `json:"names"`
	Settings settings          `json:"settings"`
	Looks    map[string]look   `json:"looks"`
	CanUndo  bool              `json:"canUndo"`
}

func (s *server) state() stateReply {
	r := stateReply{Version: version, Found: s.c.Root != "", Accounts: []string{}}
	if !r.Found {
		return r
	}
	r.Running, r.SignedIn = claudeRunning(), s.signedIn()
	r.Saved, r.Names, r.Settings = s.c.savedLogins(), s.c.names(), s.c.settings()
	removed, seen := s.c.removedAccounts(), map[string]bool{}
	add := func(id string) {
		if id != "" && !seen[id] && !removed[strings.ToLower(id)] {
			seen[id] = true
			r.Accounts = append(r.Accounts, id)
		}
	}
	ents, _ := os.ReadDir(s.c.Root)
	for _, e := range ents {
		if e.IsDir() {
			add(e.Name())
		}
	}
	for id := range r.Saved {
		add(id)
	}
	add(r.SignedIn)
	r.Looks, r.CanUndo = s.c.looks(r.Accounts), s.c.canUndo()
	return r
}

type checkReply struct {
	Counts  map[string]int `json:"counts"`
	Rows    []chatRow      `json:"rows"`
	CanUndo bool           `json:"canUndo"`
}

func (s *server) check() (any, error) {
	s.say("Reading each account's chat list...")
	s.c.indexTranscripts()
	accts, err := s.c.accounts()
	if err != nil {
		return nil, err
	}
	s.say("Comparing chats across accounts...")
	rows, err := s.c.overview(accts)
	if err != nil {
		return nil, err
	}
	r := checkReply{map[string]int{}, rows, s.c.canUndo()}
	for _, a := range accts {
		n := 0
		for _, k := range a.cards {
			if !k.deletedHere && a.shows(k) {
				n++
			}
		}
		r.Counts[a.id] = n
	}
	return r, nil
}

func pick(accts []*account, id string) []*account {
	if id == "" {
		return accts
	}
	for _, a := range accts {
		if a.id == id {
			return []*account{a}
		}
	}
	return nil
}

func (s *server) sync(from, to string, keys []string, decide map[string]string) (syncResult, error) {
	s.say("Comparing chats...")
	s.c.indexTranscripts()
	accts, err := s.c.accounts()
	if err != nil {
		return syncResult{}, err
	}
	plan, held, err := s.c.plan(pick(accts, from), pick(accts, to), decide)
	if err != nil {
		return syncResult{}, err
	}
	if len(keys) > 0 {
		held = 0
		want := map[string]bool{}
		for _, k := range keys {
			want[k] = true
		}
		var some []entry
		for _, e := range plan {
			if want[e.Key] {
				some = append(some, e)
			}
		}
		plan = some
	}
	s.say("Updating your accounts...")
	r, err := s.c.runPlan(plan)
	r.Held = held
	return r, err
}

// Closes Claude if it's open, does fn, and opens Claude again if it was open.
func (s *server) whileClosed(fn func() (any, error)) (any, error) {
	was := claudeRunning()
	if was {
		s.say("Waiting for Claude to close...")
		if !closeClaude() {
			return nil, errors.New("Claude didn't close. Quit it (Cmd+Q), then try again.")
		}
	}
	v, err := fn()
	if was {
		s.say("Opening Claude again...")
		if e := openClaude(); e != nil {
			logf("open: %v", e)
		}
	}
	return v, err
}

// Whether this only deletes chats that the signed-in account doesn't have:
// then Claude can stay open.
func (s *server) deletesElsewhere(q request) bool {
	for _, k := range q.Keys {
		if q.Decide[k] != "delete" || s.c.inOpenAccount(k) {
			return false
		}
	}
	return len(q.Keys) > 0
}

type request struct {
	Id, Name, From, To, Mode, Theme, Color, Icon string
	Keys                                         []string
	Decide                                       map[string]string
	Sync, Data                                   bool
}

func (s *server) do(op string, q request) (any, error) {
	switch op {
	case "check":
		return s.check()
	case "sync":
		fn := func() (any, error) { return s.sync(q.From, q.To, q.Keys, q.Decide) }
		if s.deletesElsewhere(q) {
			return fn()
		}
		return s.whileClosed(fn)
	case "undo":
		return s.whileClosed(func() (any, error) { s.say("Putting things back..."); return s.c.undo() })
	case "switch": // Id "" : to the sign-in screen, to add an account
		r := struct {
			Sync      *syncResult
			OpenError string
		}{}
		was := claudeRunning()
		if was {
			s.say("Waiting for Claude to close...")
			if !closeClaude() {
				return nil, errors.New("Claude didn't close. Quit it (Cmd+Q), then try again.")
			}
		}
		err := func() error {
			if q.Sync {
				s.say("Syncing chats first, so nothing is left behind...")
				sr, err := s.sync("", "", nil, nil)
				if err != nil {
					return err
				}
				r.Sync = &sr
			}
			s.say("Switching sign-in...")
			return s.c.switchLogin(q.Id)
		}()
		if err != nil {
			if was {
				openClaude()
			}
			return nil, err
		}
		s.say("Opening Claude...")
		if e := openClaude(); e != nil {
			r.OpenError = e.Error()
		}
		return r, nil
	case "rename":
		if q.Color != "" {
			if err := s.c.setLook(q.Id, look{q.Color, q.Icon}); err != nil {
				return nil, err
			}
		}
		return nil, s.c.rename(q.Id, q.Name)
	case "forget":
		return nil, s.c.forgetLogin(q.Id)
	case "remove":
		return nil, s.c.removeAccount(q.Id, q.Data)
	case "settings":
		return nil, s.c.saveSettings(settings{q.Mode, q.Sync, q.Theme})
	case "open":
		return nil, openClaude()
	case "quit":
		if !closeClaude() {
			return nil, errors.New("Claude didn't close. Quit it with Cmd+Q.")
		}
		return nil, nil
	case "report":
		return nil, copyText(s.report())
	case "update":
		return newer(latest, version)
	case "site":
		return nil, openBrowser("https://clodhopper.pages.dev/")
	case "exit":
		select {
		case s.leave <- true:
		default:
		}
		return nil, nil
	}
	return nil, errors.New("unknown request")
}

// These are about the app, not the chats: they work without Claude, and don't wait for a check.
var ownOps = map[string]bool{"report": true, "update": true, "site": true, "exit": true}

// Leads to the newest version's page, whose address ends in its number.
const latest = "https://github.com/SalamunKawlam/ClodHopper/releases/latest"

type updateReply struct{ Now, New string } // New "": nothing newer

// Only when asked: the app never goes online by itself.
func newer(link, now string) (any, error) {
	c := http.Client{Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	q, err := http.NewRequest(http.MethodHead, link, nil)
	if err != nil {
		return nil, err
	}
	q.Header.Set("User-Agent", "ClodHopper")
	r, err := c.Do(q)
	if err != nil {
		return nil, err
	}
	r.Body.Close()
	parts := func(v string) (n [3]int, ok bool) {
		k, _ := fmt.Sscanf(v, "%d.%d.%d", &n[0], &n[1], &n[2])
		return n, k == 3
	}
	_, tag, _ := strings.Cut(r.Header.Get("Location"), "/releases/tag/v")
	there, ok := parts(tag)
	if !ok {
		return nil, fmt.Errorf("GitHub didn't say which version is the newest (%s)", r.Status)
	}
	if here, _ := parts(now); slices.Compare(there[:], here[:]) > 0 {
		return updateReply{now, tag}, nil
	}
	return updateReply{Now: now}, nil
}

// What a tester can send back when something goes wrong: where things are and
// what failed. No sign-in data, account ids, names or chat titles.
func (s *server) report() string {
	var b strings.Builder
	p := func(f string, a ...any) { fmt.Fprintf(&b, f+"\n", a...) }
	yes := func(path string) string {
		if exists(path) {
			return "yes"
		}
		return "no"
	}
	p("ClodHopper for Mac %s, %s, %s", version, osVersion(), runtime.GOARCH)
	p("Claude data: %s", hideHome(s.c.AppDir))
	if tops, err := os.ReadDir(filepath.Dir(s.c.Store)); err == nil {
		for _, e := range tops { // is there a second Claude folder?
			if claudeName.MatchString(e.Name()) {
				o, _ := readObject(filepath.Join(filepath.Dir(s.c.Store), e.Name(), "config.json"))
				p("  folder %s: signed in %v", e.Name(), o != nil && hasToken(o))
			}
		}
	}
	if s.c.Root != "" {
		p("Code-tab folder there: %s", yes(s.c.Root))
		for _, n := range append(append([]string{}, loginDirs...), loginFiles...) {
			p("  %s: %s", n, yes(filepath.Join(s.c.AppDir, filepath.FromSlash(n))))
		}
		if cfg, err := s.c.config(); err != nil {
			p("config.json: %v", anyID.ReplaceAllString(hideHome(err.Error()), "<id>"))
		} else {
			for _, k := range loginKeys {
				p("  setting %s: %v", k, cfg.get(k) != nil)
			}
		}
		s.c.indexTranscripts()
		accts, err := s.c.accounts()
		p("Accounts: %d (could not read: %v), saved sign-ins: %d, conversation files: %d", len(accts), err != nil, len(s.c.savedLogins()), len(s.c.transcripts))
		opened, here := s.c.openedOrgs(), s.signedIn()
		p("Claude's log says which workspace it opened, for %d accounts", len(opened))
		for i, a := range accts {
			at := map[string]int{}
			for _, k := range a.cards {
				at[strings.ToLower(k.org)]++
			}
			log := opened[strings.ToLower(a.id)]
			p("  account %d: %d chats, %d deleted, signed in now: %v", i+1, len(a.cards), len(a.deleted), strings.EqualFold(a.id, here))
			for j, o := range a.orgs {
				p("    workspace %d: %d chats, open: %v, opened last in Claude's log: %v", j+1, at[strings.ToLower(o)], strings.EqualFold(o, a.active), strings.EqualFold(o, log))
			}
			p("    open one known: %v, has a folder: %v", a.active != "", a.active != "" && exists(filepath.Join(a.path, a.active)))
		}
		p("Claude open: %v", claudeRunning())
		p("%s", anyID.ReplaceAllString(hideHome(claudeDetails()), "<id>"))
		if ents, err := os.ReadDir(s.c.AppDir); err == nil {
			var names []string
			for _, e := range ents {
				names = append(names, e.Name())
			}
			p("In Claude's folder: %s", anyID.ReplaceAllString(strings.Join(names, ", "), "<id>"))
		}
	}
	if l, err := os.ReadFile(logPath); err == nil {
		lines := strings.Split(strings.TrimSpace(string(l)), "\n")
		p("Log:\n%s", strings.Join(lines[max(0, len(lines)-60):], "\n"))
	}
	return b.String()
}

func (s *server) handler(token, host string) http.Handler {
	mux := http.NewServeMux()
	base := "/" + token
	mux.HandleFunc("GET "+base+"/{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; img-src data:; font-src 'self'; frame-ancestors 'none'")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Write(page)
	})
	mux.HandleFunc("GET "+base+"/font.woff2", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "font/woff2")
		w.Write(font)
	})
	reply := func(w http.ResponseWriter, v any, err error) {
		out := map[string]any{"result": v}
		if err != nil {
			out["error"] = hideHome(err.Error())
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(out)
	}
	mux.HandleFunc("GET "+base+"/state", func(w http.ResponseWriter, r *http.Request) { reply(w, s.state(), nil) })
	mux.HandleFunc("POST "+base+"/view/{view}", func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		s.view = r.PathValue("view")
		s.mu.Unlock()
		select {
		case s.turned <- true:
		default:
		}
		reply(w, nil, nil)
	})
	mux.HandleFunc("POST "+base+"/do/{op}", func(w http.ResponseWriter, r *http.Request) {
		var q request
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&q); err != nil {
			reply(w, nil, err)
			return
		}
		op := r.PathValue("op")
		if s.c.Root == "" && !ownOps[op] {
			reply(w, nil, errors.New("Claude hasn't been opened on this Mac yet."))
			return
		}
		s.mu.Lock()
		s.busy++
		s.mu.Unlock()
		if !ownOps[op] || op == "report" {
			s.work.Lock()
			defer s.work.Unlock()
		}
		start := time.Now()
		v, err := s.do(op, q)
		s.mu.Lock()
		s.busy--
		s.mu.Unlock()
		if err != nil {
			logf("%s failed: %v", op, err)
		} else {
			logf("%s done in %.1fs", op, time.Since(start).Seconds())
		}
		reply(w, v, err)
	})
	mux.HandleFunc("GET "+base+"/events", func(w http.ResponseWriter, r *http.Request) {
		ch := make(chan event, 32)
		s.mu.Lock()
		s.clients[ch] = true
		s.seen = true
		s.mu.Unlock()
		defer func() {
			s.mu.Lock()
			delete(s.clients, ch)
			s.lastGone = time.Now()
			s.mu.Unlock()
		}()
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-store")
		fl, _ := w.(http.Flusher)
		fmt.Fprint(w, ": hello\n\n")
		fl.Flush()
		beat := time.NewTicker(30 * time.Second)
		defer beat.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case <-beat.C:
				if _, err := fmt.Fprint(w, ": beat\n\n"); err != nil {
					return
				}
			case e := <-ch:
				b, _ := json.Marshal(e)
				fmt.Fprintf(w, "data: %s\n\n", b)
			}
			fl.Flush()
		}
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != host { // a web page elsewhere pointing its own name at this Mac
			http.Error(w, "no", http.StatusForbidden)
			return
		}
		mux.ServeHTTP(w, r)
	})
}

// How long to wait before looking at Claude again: short while the window is in
// front, longer behind another one. 0: not until it can be seen again.
func pause(view string) time.Duration {
	switch view {
	case "hidden":
		return 0
	case "behind":
		return 5 * time.Second
	}
	return 2 * time.Second
}

// Tells the page when Claude opens, closes or signs in to another account.
func (s *server) watch() {
	var last string
	var claude glance
	for {
		if s.c.Root != "" {
			now := fmt.Sprint(claude.running(), s.signedIn())
			if last != "" && now != last {
				s.send(event{Changed: true})
			}
			last = now
		}
		s.mu.Lock()
		wait := pause(s.view)
		s.mu.Unlock()
		var next <-chan time.Time
		if wait > 0 {
			next = time.After(wait)
		}
		select {
		case <-next:
		case <-s.turned:
		}
	}
}
func (s *server) shown() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.seen
}

// Shows the window and returns once it's closed and nothing is being changed.
func (s *server) serveWindow(store, url string) {
	started := time.Now()
	win, err := openWindow(store, url)
	closed := make(chan bool, 1)
	if err != nil {
		logf("window: %v", err)
		win = nil
	} else {
		go func(c *exec.Cmd) { logf("window ended: %v", c.Wait()); closed <- true }(win)
	}
	browser := false
	useBrowser := func() {
		browser = true
		started = time.Now()
		if win != nil {
			win.Process.Kill()
		}
		if err := openBrowser(url); err != nil {
			logf("browser: %v", err)
		}
	}
	if win == nil {
		useBrowser()
	}
	windowClosed, leaving := false, false
	for {
		// Once the window is up, only its closing matters.
		wait := 500 * time.Millisecond
		if s.shown() && !windowClosed {
			wait = time.Minute
			if browser {
				wait = 2 * time.Second
			}
		}
		if leaving {
			wait = 100 * time.Millisecond
		}
		select {
		case <-closed:
			windowClosed = true
		case <-s.leave:
			leaving = true
			if !browser {
				win.Process.Kill()
			}
		case <-time.After(wait):
		}
		s.mu.Lock()
		seen, clients, busy, gone := s.seen, len(s.clients), s.busy, time.Since(s.lastGone)
		s.mu.Unlock()
		switch {
		case !browser && !seen && (windowClosed || time.Since(started) > 8*time.Second):
			logf("the window didn't load; using the browser")
			useBrowser()
		case busy > 0:
		case browser && leaving:
			return
		case !browser && windowClosed:
			return
		case browser && !seen && time.Since(started) > time.Minute:
			return
		case browser && seen && clients == 0 && gone > 10*time.Second:
			return
		}
	}
}

func main() {
	home, _ := os.UserHomeDir()
	if h := os.Getenv("CA_HOME"); h != "" {
		home = h
	}
	homeDir = home
	support := supportDir(home)
	if d := os.Getenv("CA_SUPPORT"); d != "" {
		support = d
	}
	store := filepath.Join(support, "ClaudeAccountSwitcher")
	if d := os.Getenv("CA_STORE"); d != "" {
		store = d
	}
	if err := os.MkdirAll(store, 0o700); err != nil {
		showAlert("Couldn't make this app's folder: " + err.Error())
		os.Exit(1)
	}
	logPath = filepath.Join(store, "log.txt")
	lock, err := lockApp(filepath.Join(store, "app.lock"))
	if err != nil {
		showAlert("ClodHopper is already open.")
		return
	}
	defer lock.Close()

	c := &Core{Root: findRoot(support), Projects: filepath.Join(home, ".claude", "projects"), Store: store, ClaudeLog: filepath.Join(home, "Library", "Logs", "Claude", "main.log"), running: claudeRunning, trash: moveToTrash(store)}
	if c.Root != "" {
		c.AppDir = filepath.Dir(c.Root)
		claudeData = c.AppDir
		c.repairLogins()
	}
	if len(os.Args) > 1 {
		os.Exit(command(c, os.Args[1:]))
	}
	logf("started %s on %s %s, data found: %v", version, osVersion(), runtime.GOARCH, c.Root != "")

	addr := "127.0.0.1:0"
	if p := os.Getenv("CA_PORT"); p != "" {
		addr = "127.0.0.1:" + p
	}
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		showAlert("Couldn't start: " + err.Error())
		os.Exit(1)
	}
	raw := make([]byte, 16)
	rand.Read(raw)
	token := hex.EncodeToString(raw)
	if t := os.Getenv("CA_TOKEN"); t != "" && runtime.GOOS != "darwin" {
		token = t
	}
	s := &server{c: c, clients: map[chan event]bool{}, turned: make(chan bool, 1), leave: make(chan bool, 1)}
	host := ln.Addr().String()
	go http.Serve(ln, s.handler(token, host))
	go s.watch()
	s.serveWindow(store, "http://"+host+"/"+token+"/")
	logf("closed")
}

// For tests: do one thing and print the result as JSON.
func command(c *Core, args []string) int {
	s := &server{c: c, clients: map[chan event]bool{}, turned: make(chan bool, 1), leave: make(chan bool, 1)}
	var q request
	if len(args) > 1 {
		if err := json.Unmarshal([]byte(args[1]), &q); err != nil {
			fmt.Println(err)
			return 2
		}
	}
	v, err := any(nil), error(nil)
	if args[0] == "state" {
		v = s.state()
	} else {
		v, err = s.do(args[0], q)
	}
	b, _ := json.Marshal(v)
	fmt.Println(string(b))
	if err != nil {
		fmt.Println("ERROR: " + err.Error())
		return 1
	}
	return 0
}
