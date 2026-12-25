package main

// Looking for a newer version on GitHub, and installing it.

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// Tests put a pretend GitHub here.
var releases = "https://github.com/SalamunKawlam/ClodHopper/releases"

// Tests put a pretend app here.
var installed, openAgain = bundle, reopen

const (
	updateFile = "ClodHopper.for.Mac.zip"
	appInZip   = "ClodHopper for Mac/ClodHopper.app"
)

type updateReply struct{ Now, New string } // New "": nothing newer

func versionParts(v string) (n [3]int, ok bool) {
	k, _ := fmt.Sscanf(v, "%d.%d.%d", &n[0], &n[1], &n[2])
	return n, k == 3 && v == fmt.Sprintf("%d.%d.%d", n[0], n[1], n[2])
}

func isNewer(there, here string) bool {
	a, ok := versionParts(there)
	b, _ := versionParts(here)
	return ok && slices.Compare(a[:], b[:]) > 0
}

// The "latest" link leads to the newest version's page, whose address ends in its number.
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
	_, tag, _ := strings.Cut(r.Header.Get("Location"), "/releases/tag/v")
	if _, ok := versionParts(tag); !ok {
		return nil, fmt.Errorf("GitHub didn't say which version is the newest (%s)", r.Status)
	}
	if isNewer(tag, now) {
		return updateReply{now, tag}, nil
	}
	return updateReply{Now: now}, nil
}

// What's known about updates, kept between starts.
type updateNote struct {
	Newest     string // the newest version GitHub had
	Asked      int64  // when it was asked (Unix time)
	Installing string // set right before the app closes for an update
}

func (s *server) notePath() string { return filepath.Join(s.c.Store, "update.json") }
func (s *server) note() (n updateNote) {
	readJSON(s.notePath(), &n)
	return n
}

// The update that's out, or "".
func (s *server) waiting() string {
	if n := s.note(); isNewer(n.Newest, version) {
		return n.Newest
	}
	return ""
}

func (s *server) lookForUpdate() (updateReply, error) {
	v, err := newer(releases+"/latest", version)
	if err != nil {
		return updateReply{}, err
	}
	r := v.(updateReply)
	n := updateNote{Newest: version, Asked: time.Now().Unix()}
	if r.New != "" {
		n.Newest = r.New
	}
	return r, writeJSON(s.notePath(), n)
}

// At most once each time the app is opened, and once a day: a moment after everything has
// loaded, when nothing else is going on. Without an answer, it's left until the app is
// opened another time.
func (s *server) lookQuietly(now time.Time) bool {
	s.mu.Lock()
	ready := !s.looked && s.busy == 0 && !s.loaded.IsZero() && now.Sub(s.loaded) >= 5*time.Second
	s.looked = s.looked || ready
	s.mu.Unlock()
	if !ready {
		return false
	}
	if since := now.Unix() - s.note().Asked; since >= 0 && since < 24*60*60 {
		return false
	}
	go func() {
		before := s.waiting()
		if r, err := s.lookForUpdate(); err != nil {
			logf("looking for an update: %v", err)
		} else if r.New != before {
			s.send(event{Changed: true})
		}
	}()
	return true
}

// After a start: did the update before it work? "done", "failed" or "" (there was none).
func (s *server) afterUpdate() string {
	n := s.note()
	if n.Installing == "" {
		return ""
	}
	done := n.Installing == version
	n.Installing = ""
	writeJSON(s.notePath(), n)
	if done {
		return "done"
	}
	return "failed"
}

func open(link string) (*http.Response, error) {
	q, err := http.NewRequest(http.MethodGet, link, nil)
	if err != nil {
		return nil, err
	}
	q.Header.Set("User-Agent", "ClodHopper")
	c := http.Client{Timeout: 5 * time.Minute}
	r, err := c.Do(q)
	if err != nil {
		logf("downloading: %v", err)
		return nil, errors.New("GitHub can't be reached. Check your internet connection.")
	}
	if r.StatusCode != http.StatusOK {
		r.Body.Close()
		return nil, fmt.Errorf("GitHub can't send the file right now (error %d).", r.StatusCode)
	}
	return r, nil
}

// The checksum of the file in a version's checksums.txt.
func checksum(v string) (string, error) {
	r, err := open(releases + "/download/v" + v + "/checksums.txt")
	if err != nil {
		return "", err
	}
	defer r.Body.Close()
	text, err := io.ReadAll(io.LimitReader(r.Body, 1<<20))
	if err != nil {
		return "", err
	}
	for line := range strings.Lines(string(text)) {
		if f := strings.Fields(line); len(f) == 2 && strings.TrimPrefix(f[1], "*") == updateFile && len(f[0]) == 2*sha256.Size {
			return f[0], nil
		}
	}
	return "", errors.New("The checksum of this version's file is missing.")
}

// Downloads a version, and checks it against the release's checksums.txt. (GitHub's API knows the
// checksums too, but it answers only 60 times an hour for everyone on the same internet connection.)
func download(v, to string) error {
	sum, err := checksum(v)
	if err != nil {
		return err
	}
	r, err := open(releases + "/download/v" + v + "/" + updateFile)
	if err != nil {
		return err
	}
	defer r.Body.Close()
	f, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	is := sha256.New()
	_, err = io.Copy(io.MultiWriter(f, is), io.LimitReader(r.Body, 256<<20))
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil && !strings.EqualFold(hex.EncodeToString(is.Sum(nil)), sum) {
		err = errors.New("The download is damaged.")
	}
	return err
}

// Puts the update in the app's place. It opens once this copy has closed.
func (s *server) install() (err error) {
	v := s.waiting()
	if v == "" {
		return errors.New("There is no newer version.")
	}
	app, err := installed()
	if err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(filepath.Dir(app), ".clodhopper.") // in the same place, so moving it is one step
	if err != nil {
		return err
	}
	old := filepath.Join(tmp, "old.app")
	moved := false
	defer func() {
		if err == nil {
			return // the old one goes once the new one has opened: see reopen
		}
		if moved {
			os.RemoveAll(app)
			if e := os.Rename(old, app); e != nil {
				logf("putting the old version back: %v", e)
				return // it's still in tmp
			}
		}
		os.RemoveAll(tmp)
	}()
	s.say("Downloading...")
	zip, dir := filepath.Join(tmp, "app.zip"), filepath.Join(tmp, "new")
	if err = download(v, zip); err != nil {
		return err
	}
	if err = unpack(zip, dir); err != nil {
		return err
	}
	fresh := filepath.Join(dir, filepath.FromSlash(appInZip))
	info, _ := os.ReadFile(filepath.Join(fresh, "Contents", "Info.plist"))
	if !strings.Contains(string(info), "<string>"+v+"</string>") || !exists(filepath.Join(fresh, "Contents", "MacOS", "clodhopper")) {
		return errors.New("The download is a different version.")
	}
	s.say("Installing...")
	if err = os.Rename(app, old); err != nil {
		return err
	}
	moved = true
	if err = os.Rename(fresh, app); err != nil {
		return err
	}
	n := s.note()
	n.Installing = v
	if err = writeJSON(s.notePath(), n); err != nil {
		return err
	}
	if err = openAgain(app, tmp); err != nil {
		n.Installing = ""
		writeJSON(s.notePath(), n)
		return err
	}
	s.quit()
	return nil
}

func (s *server) quit() {
	select {
	case s.leave <- true:
	default:
	}
}
