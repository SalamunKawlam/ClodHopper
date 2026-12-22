package main

import "testing"

func TestFindingClaude(t *testing.T) {
	ps := parseProcs(`    1 /sbin/launchd
  501 /Applications/Claude.app/Contents/MacOS/Claude
  502 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)
  503 /Users/x/Library/Application Support/Claude/claude-code/2.1/claude.app/Contents/MacOS/claude
  504 /Applications/Claude.app/Contents/Helpers/chrome-native-host
  505 /Applications/ClodHopper.app/Contents/MacOS/clodhopper
  601 /Users/x/Downloads/Claude 2.app/Contents/MacOS/Claude
  602 /Users/x/Downloads/Claude 2.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper
  701 /Applications/Assistant.app/Contents/MacOS/Assistant
  702 /Applications/Assistant.app/Contents/Frameworks/H.app/Contents/MacOS/H
`)
	ids := func(l []proc) (s []int) {
		for _, p := range l {
			s = append(s, p.pid)
		}
		return
	}
	same := func(a, b []int) bool {
		if len(a) != len(b) {
			return false
		}
		for i := range a {
			if a[i] != b[i] {
				return false
			}
		}
		return true
	}
	if got := ids(desktopFrom(ps, 0)); !same(got, []int{501, 502, 601, 602}) {
		t.Error(got)
	}
	// Renamed altogether: found through the lock in Claude's data folder.
	if got := ids(desktopFrom(ps, lockPid("Some-Mac.local-701"))); !same(got, []int{501, 502, 601, 602, 701, 702}) {
		t.Error(got)
	}
	// A stale lock whose number now belongs to something else.
	if got := ids(desktopFrom(ps[:1], 1)); len(got) != 0 {
		t.Error(got)
	}
	if lockPid("") != 0 || lockPid("odd") != 0 {
		t.Error("lock")
	}
}
