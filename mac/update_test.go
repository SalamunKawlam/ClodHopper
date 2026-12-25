package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type pretendGitHub struct {
	newest, sum string
	file        []byte
	down        bool
	asked       atomic.Int32
}

func (g *pretendGitHub) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch p := r.URL.Path; {
	case p == "/releases/latest":
		g.asked.Add(1)
		w.Header().Set("Location", "https://github.com/SalamunKawlam/ClodHopper/releases/tag/v"+g.newest)
		w.WriteHeader(http.StatusFound)
	case g.down:
		w.WriteHeader(http.StatusForbidden)
	case p == "/releases/download/v9.9.9/checksums.txt":
		none := strings.Repeat("0", 64)
		fmt.Fprintf(w, "%s  x%s\n%s  %s\n%s  other.zip\n", none, updateFile, g.sum, updateFile, none)
	case p == "/releases/download/v9.9.9/"+updateFile:
		w.Write(g.file)
	default:
		http.NotFound(w, r)
	}
}

func appZip(t *testing.T, v string) []byte {
	var b bytes.Buffer
	z := zip.NewWriter(&b)
	for name, text := range map[string]string{"Contents/Info.plist": "<string>" + v + "</string>", "Contents/MacOS/clodhopper": "new"} {
		h := &zip.FileHeader{Name: appInZip + "/" + name, Method: zip.Deflate, Modified: time.Now()}
		h.SetMode(0o755)
		w, err := z.CreateHeader(h)
		if err != nil {
			t.Fatal(err)
		}
		w.Write([]byte(text))
	}
	if err := z.Close(); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

var wasReleases = releases

// A server with a pretend GitHub, and an installed app that says "old".
func updateWorld(t *testing.T) (*server, *pretendGitHub, string) {
	store, apps := t.TempDir(), t.TempDir()
	t.Setenv("CA_STORE", store)
	app := filepath.Join(apps, "ClodHopper.app")
	program := filepath.Join(app, "Contents", "MacOS", "clodhopper")
	if err := os.MkdirAll(filepath.Dir(program), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(program, []byte("old"), 0o700); err != nil {
		t.Fatal(err)
	}
	g := &pretendGitHub{newest: "9.9.9", file: appZip(t, "9.9.9")}
	web := httptest.NewServer(g)
	releases = web.URL + "/releases"
	installed = func() (string, error) { return app, nil }
	openAgain = func(_, tmp string) error { return os.RemoveAll(tmp) }
	t.Cleanup(func() {
		web.Close()
		releases, installed, openAgain = wasReleases, bundle, reopen
	})
	sum := sha256.Sum256(g.file)
	g.sum = hex.EncodeToString(sum[:])
	return &server{c: &Core{Store: store}, clients: map[chan event]bool{}, leave: make(chan bool, 1)}, g, program
}

func TestLookingQuietly(t *testing.T) {
	s, g, _ := updateWorld(t)
	page := make(chan event, 1)
	s.clients[page] = true
	now := time.Now()
	if s.lookQuietly(now) {
		t.Error("asked before everything had loaded")
	}
	s.loaded = now
	if s.lookQuietly(now.Add(time.Second)) {
		t.Error("asked right after loading")
	}
	s.busy = 1
	if s.lookQuietly(now.Add(6 * time.Second)) {
		t.Error("asked while something was going on")
	}
	s.busy = 0
	if !s.lookQuietly(now.Add(6 * time.Second)) {
		t.Fatal("didn't ask")
	}
	select {
	case <-page:
	case <-time.After(5 * time.Second):
		t.Fatal("the page wasn't told")
	}
	if s.waiting() != "9.9.9" || s.state().Newest != "9.9.9" {
		t.Error("not remembered:", s.note())
	}
	if s.lookQuietly(now.Add(48 * time.Hour)) {
		t.Error("asked again while the app stayed open")
	}
	s.looked = false // opened again
	if s.lookQuietly(now.Add(time.Hour)) || g.asked.Load() != 1 {
		t.Error("asked twice in a day:", g.asked.Load())
	}
	s.looked = false
	if !s.lookQuietly(now.Add(48 * time.Hour)) {
		t.Error("didn't ask another day")
	}
	for i := 0; g.asked.Load() < 2 && i < 50; i++ {
		time.Sleep(100 * time.Millisecond)
	}
	time.Sleep(200 * time.Millisecond) // let it finish
	if g.asked.Load() != 2 {
		t.Error("asked", g.asked.Load())
	}
}

func TestInstallingAnUpdate(t *testing.T) {
	read := func(p string) string { b, _ := os.ReadFile(p); return string(b) }
	for _, x := range []struct {
		name  string
		spoil func(*testing.T, *server, *pretendGitHub)
		want  string // in the error; "": it works
	}{
		{"works", func(*testing.T, *server, *pretendGitHub) {}, ""},
		{"damaged", func(_ *testing.T, _ *server, g *pretendGitHub) { g.file = append(g.file, 0) }, "damaged"},
		{"no checksum", func(_ *testing.T, _ *server, g *pretendGitHub) { g.sum = "" }, "checksum of this version's file is missing"},
		{"an error", func(_ *testing.T, _ *server, g *pretendGitHub) { g.down = true }, "right now (error 403)"},
		{"no internet", func(*testing.T, *server, *pretendGitHub) { releases = "http://127.0.0.1:1" }, "Check your internet connection"},
		{"another version", func(t *testing.T, _ *server, g *pretendGitHub) {
			g.file = appZip(t, "9.9.8")
			sum := sha256.Sum256(g.file)
			g.sum = hex.EncodeToString(sum[:])
		}, "different version"},
		{"won't open", func(*testing.T, *server, *pretendGitHub) {
			openAgain = func(string, string) error { return errors.New("can't open it") }
		}, "can't open"},
		{"nothing newer", func(_ *testing.T, s *server, _ *pretendGitHub) { os.Remove(s.notePath()) }, "no newer version"},
	} {
		t.Run(x.name, func(t *testing.T) {
			s, g, program := updateWorld(t)
			if r, err := s.lookForUpdate(); err != nil || r.New != "9.9.9" {
				t.Fatal(r, err)
			}
			x.spoil(t, s, g)
			err := s.install()
			if x.want == "" {
				if err != nil || read(program) != "new" || len(s.leave) != 1 {
					t.Error(err, read(program), len(s.leave))
				}
				if s.afterUpdate() != "failed" { // this is still the old program
					t.Error("the old version thinks it's the new one")
				}
				n := s.note()
				n.Installing = version
				writeJSON(s.notePath(), n)
				if s.afterUpdate() != "done" || s.afterUpdate() != "" {
					t.Error("the new version doesn't say so once")
				}
			} else {
				if err == nil || !strings.Contains(err.Error(), x.want) {
					t.Errorf("said %v, want %q", err, x.want)
				}
				if read(program) != "old" || len(s.leave) != 0 || s.afterUpdate() != "" {
					t.Error("something was changed:", read(program), len(s.leave))
				}
			}
			apps := filepath.Dir(filepath.Dir(filepath.Dir(filepath.Dir(program))))
			if left, _ := os.ReadDir(apps); len(left) != 1 {
				t.Error("left behind:", left)
			}
		})
	}
}
