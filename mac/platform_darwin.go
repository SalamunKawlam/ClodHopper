package main

import (
	_ "embed"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

func allProcs() ([]proc, error) {
	out, err := exec.Command("/bin/ps", "-axww", "-o", "pid=,comm=").Output()
	ps := parseProcs(string(out))
	if err == nil && len(ps) == 0 {
		err = errors.New("ps listed nothing")
	}
	return ps, err
}

func lockHolder() int {
	target, err := os.Readlink(filepath.Join(claudeData, "SingletonLock"))
	if claudeData == "" || err != nil {
		return 0
	}
	return lockPid(target)
}

func alive(pid int) bool { return pid > 0 && syscall.Kill(pid, 0) == nil }

func desktopProcs() ([]proc, error) {
	ps, err := allProcs()
	return desktopFrom(ps, lockHolder()), err
}

// If the list can't be read, says yes: then nothing gets changed.
func claudeRunning() bool {
	ps, err := desktopProcs()
	return err != nil || len(ps) > 0
}

func waitClosed(d time.Duration) bool {
	for end := time.Now().Add(d); time.Now().Before(end); time.Sleep(200 * time.Millisecond) {
		if !claudeRunning() {
			return true
		}
	}
	return !claudeRunning()
}

// Asks Claude to quit, then ends it if it hasn't after a few seconds.
func closeClaude() bool {
	ps, err := desktopProcs()
	lock := lockHolder()
	logf("closing Claude: %d processes, lock %v, error %v", len(ps), lock != 0, err)
	for _, p := range ps {
		if isMain(p, lock) {
			syscall.Kill(p.pid, syscall.SIGTERM)
		}
	}
	if waitClosed(6 * time.Second) {
		logf("Claude quit")
		return true
	}
	ps, _ = desktopProcs()
	for _, p := range ps {
		syscall.Kill(p.pid, syscall.SIGKILL)
	}
	ok := waitClosed(6 * time.Second)
	logf("Claude was ended: %v", ok)
	return ok
}

// For the report: how Claude shows up on this Mac.
func claudeDetails() string {
	ps, err := allProcs()
	lock := lockHolder()
	s := fmt.Sprintf("Programs listed: %d (error: %v), Claude's: %d, lock file: %v", len(ps), err, len(desktopFrom(ps, lock)), lock != 0)
	for _, p := range ps {
		if strings.Contains(strings.ToLower(p.path), "claude") || p.pid == lock {
			s += fmt.Sprintf("\n  %s (lock: %v)", p.path, p.pid == lock)
		}
	}
	return s
}

func openClaude() error {
	if exec.Command("/usr/bin/open", "-b", "com.anthropic.claudefordesktop").Run() == nil {
		return nil
	}
	if exec.Command("/usr/bin/open", "-a", "Claude").Run() == nil {
		return nil
	}
	return errors.New("Couldn't find Claude to open it. Open it from Applications.")
}

// Moves a folder to the Trash. If macOS won't, it's set aside in this app's
// own folder instead of being deleted.
func moveToTrash(store string) func(string) error {
	return func(dir string) error {
		js := `ObjC.import("Foundation"); function run(a){ return $.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError($.NSURL.fileURLWithPath(a[0]), null, null) ? "ok" : "no" }`
		exec.Command("/usr/bin/osascript", "-l", "JavaScript", "-e", js, dir).Run()
		if !exists(dir) {
			return nil
		}
		to := filepath.Join(store, "removed-chats", filepath.Base(dir)+"-"+time.Now().Format("20060102_150405"))
		if err := os.MkdirAll(filepath.Dir(to), 0o700); err != nil {
			return err
		}
		return os.Rename(dir, to)
	}
}

//go:embed window.js
var windowJS []byte

// The app's window: a web view drawn by macOS's own script runner.
func openWindow(store, url string) (*exec.Cmd, error) {
	js := filepath.Join(store, "window.js")
	if err := writeFile(js, windowJS, 0o600); err != nil {
		return nil, err
	}
	icon := ""
	if exe, err := os.Executable(); err == nil {
		icon = filepath.Join(filepath.Dir(exe), "..", "Resources", "AppIcon.icns")
	}
	cmd := exec.Command("/usr/bin/osascript", "-l", "JavaScript", js, url, icon)
	return cmd, cmd.Start()
}

// The app this program is in.
func bundle() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	app := filepath.Dir(filepath.Dir(filepath.Dir(exe)))
	if strings.Contains(app, "/AppTranslocation/") { // macOS runs a fresh download from a read-only place
		return "", errors.New("Drag ClodHopper into Applications first, and open it from there.")
	}
	if !strings.HasSuffix(app, ".app") {
		return "", errors.New("This copy isn't an app.")
	}
	return app, nil
}

func unpack(zip, to string) error { return exec.Command("/usr/bin/ditto", "-x", "-k", zip, to).Run() }

// Opens the app once this copy has closed, then clears tmp away. If the new version won't
// open, the old one in tmp comes back. macOS can need a moment before it knows a new app.
func reopen(app, tmp string) error {
	cmd := exec.Command("/bin/sh", "-c", `
while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
if open "$2" || { sleep 3; open "$2"; }; then rm -rf "$3"
else rm -rf "$2"; mv "$3/old.app" "$2" && rm -rf "$3"; open "$2"; fi`, "sh", fmt.Sprint(os.Getpid()), app, tmp)
	cmd.Dir = "/"
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true} // so it outlives this copy
	return cmd.Start()
}

func openBrowser(url string) error { return exec.Command("/usr/bin/open", url).Run() }

func copyText(s string) error {
	cmd := exec.Command("/usr/bin/pbcopy")
	cmd.Stdin = strings.NewReader(s)
	return cmd.Run()
}

func osVersion() string {
	out, _ := exec.Command("/usr/bin/sw_vers", "-productVersion").Output()
	return "macOS " + strings.TrimSpace(string(out))
}

func supportDir(home string) string { return filepath.Join(home, "Library", "Application Support") }

// One running copy at a time.
func lockApp(path string) (*os.File, error) {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		return nil, fmt.Errorf("already open: %w", err)
	}
	return f, nil
}

func showAlert(text string) {
	js := `function run(a){ const app = Application.currentApplication(); app.includeStandardAdditions = true; app.displayAlert("ClodHopper", { message: a[0] }) }`
	exec.Command("/usr/bin/osascript", "-l", "JavaScript", "-e", js, text).Run()
}
