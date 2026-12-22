package main

import (
	"strconv"
	"strings"
)

// Claude's data folder, where its running copy keeps "SingletonLock".
var claudeData string

type proc struct {
	pid  int
	path string
}

// Reads "ps -o pid=,comm=": a process id, then the program's full path.
func parseProcs(out string) []proc {
	var ps []proc
	for _, l := range strings.Split(out, "\n") {
		pid, path, ok := strings.Cut(strings.TrimSpace(l), " ")
		if n, err := strconv.Atoi(pid); ok && err == nil {
			ps = append(ps, proc{n, strings.TrimSpace(path)})
		}
	}
	return ps
}

// The process id in a SingletonLock link ("computer-name-1234"), 0 if none.
func lockPid(target string) int {
	n, _ := strconv.Atoi(target[strings.LastIndex(target, "-")+1:])
	return n
}

const mainPart = ".app/Contents/MacOS/"

func isMain(p proc, lock int) bool {
	return strings.Contains(p.path, mainPart) && !strings.Contains(p.path, "/claude-code/") &&
		(strings.HasSuffix(p.path, mainPart+"Claude") || p.pid == lock)
}

// Claude's desktop app and its helpers, whatever the app was renamed to. Not
// Claude Code's own "claude" (kept under .../claude-code/), nor the helper
// that Chrome starts for its extension.
func desktopFrom(ps []proc, lock int) []proc {
	bundles := []string{"/Claude.app/Contents/"}
	for _, p := range ps {
		if isMain(p, lock) {
			bundles = append(bundles, p.path[:strings.Index(p.path, mainPart)]+".app/Contents/")
		}
	}
	var out []proc
	for _, p := range ps {
		if strings.Contains(p.path, "/claude-code/") || strings.HasSuffix(p.path, "/chrome-native-host") {
			continue
		}
		for _, b := range bundles {
			if strings.Contains(p.path, b) {
				out = append(out, p)
				break
			}
		}
	}
	return out
}
