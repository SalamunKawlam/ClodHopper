//go:build !darwin

package main

// Stand-ins for testing the shared code on another system. Claude is never
// really started or closed here: a file says whether it's "running".

import (
	"archive/zip"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
)

func fake() string { return filepath.Join(os.Getenv("CA_STORE"), "fake-claude-running") }

func claudeRunning() bool { return exists(fake()) }

var listings int // how often the "programs" were listed

func desktopProcs() ([]proc, error) {
	listings++
	if claudeRunning() {
		return []proc{{pid: 1}}, nil
	}
	return nil, nil
}
func alive(pid int) bool { return pid > 0 && claudeRunning() }
func lockHolder() int    { return 1 }
func closeClaude() bool {
	note("close")
	os.Remove(fake())
	return !claudeRunning()
}
func openClaude() error {
	note("open")
	if os.Getenv("CA_FAKE_NO_CLAUDE") != "" {
		return errors.New("Couldn't find Claude to open it. Open it from Applications.")
	}
	return os.WriteFile(fake(), nil, 0o600)
}
func claudeDetails() string { return "test" }
func note(s string) {
	if f, err := os.OpenFile(filepath.Join(os.Getenv("CA_STORE"), "fake-claude-log.txt"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600); err == nil {
		f.WriteString(s + "\n")
		f.Close()
	}
}
func moveToTrash(store string) func(string) error {
	return func(dir string) error { return os.Rename(dir, filepath.Join(store, "trashed-"+filepath.Base(dir))) }
}
func openWindow(string, string) (*exec.Cmd, error) { return nil, errors.New("no window here") }
func openBrowser(string) error                     { return nil }
func copyText(s string) error {
	return os.WriteFile(filepath.Join(os.Getenv("CA_STORE"), "copied.txt"), []byte(s), 0o600)
}
func bundle() (string, error) {
	if app := os.Getenv("CA_APP"); app != "" {
		return app, nil
	}
	return "", errors.New("no app here")
}
func unpack(from, to string) error {
	z, err := zip.OpenReader(from)
	if err != nil {
		return err
	}
	defer z.Close()
	return os.CopyFS(to, z)
}
func reopen(app, tmp string) error {
	if os.Getenv("CA_FAKE_NO_OPEN") != "" {
		return errors.New("can't open it")
	}
	note("reopen")
	return os.RemoveAll(tmp)
}
func osVersion() string                { return "test system" }
func supportDir(home string) string    { return filepath.Join(home, "Library", "Application Support") }
func lockApp(string) (*os.File, error) { return nil, nil }
func showAlert(string)                 {}
