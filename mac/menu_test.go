package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestLookingForAnUpdate(t *testing.T) {
	to := ""
	var asked *http.Request
	github := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked = r
		w.Header().Set("Location", "https://github.com/SalamunKawlam/ClodHopper/releases"+to)
		w.WriteHeader(http.StatusFound)
	}))
	for _, x := range []struct{ to, want string }{
		{"/tag/v1.10.0", "1.10.0"}, {"/tag/v2.0.0", "2.0.0"}, {"/tag/v1.9.0", ""}, {"/tag/v1.8.9", ""}, {"", "error"}, {"/tag/vnew", "error"},
	} {
		to = x.to
		v, err := newer(github.URL, "1.9.0")
		if err != nil {
			if x.want != "error" {
				t.Errorf("%q: %v", x.to, err)
			}
		} else if r := v.(updateReply); r.New != x.want || r.Now != "1.9.0" {
			t.Errorf("%q: %+v, want %q", x.to, r, x.want)
		}
	}
	if asked.Method != http.MethodHead || asked.UserAgent() != "ClodHopper" {
		t.Error("asked with", asked.Method, asked.Header)
	}
	github.Close()
	if _, err := newer(github.URL, "1.9.0"); err == nil {
		t.Error("no internet: no error")
	}
}

// The app's own menu works before Claude was ever opened, and while chats are being checked.
func TestQuittingFromTheMenu(t *testing.T) {
	s := &server{c: &Core{}, clients: map[chan event]bool{}, leave: make(chan bool, 1)}
	h := s.handler("k", "h")
	do := func(op string) string {
		r := httptest.NewRequest("POST", "/k/do/"+op, strings.NewReader("{}"))
		r.Host = "h"
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Body.String()
	}
	s.work.Lock()
	for range 2 { // clicked twice
		if said := do("exit"); strings.Contains(said, "error") {
			t.Error(said)
		}
	}
	s.work.Unlock()
	if len(s.leave) != 1 {
		t.Error("the app wasn't told to quit")
	}
	if said := do("sync"); !strings.Contains(said, "error") {
		t.Error("a sync without Claude's folder:", said)
	}
	if s.busy != 0 {
		t.Error("still busy:", s.busy)
	}
}

func TestOneVersionEverywhere(t *testing.T) {
	here, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	for path, find := range map[string]string{
		filepath.Join(filepath.Dir(here), "windows", "Claude-Accounts.ps1"): `script:Version = '([\d.]+)'`,
		filepath.Join(here, "build", "main.go"):                             `CFBundleShortVersionString</key>\s*<string>([\d.]+)`,
	} {
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if m := regexp.MustCompile(find).FindSubmatch(b); m == nil || string(m[1]) != version {
			t.Errorf("%s has %q, this app %s", path, m, version)
		}
	}
}
