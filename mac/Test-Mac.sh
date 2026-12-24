#!/bin/bash
# Tries the signed app on one of GitHub's Macs (see .github/workflows/build.yml):
#   bash mac/Test-Mac.sh <signed zip> <unsigned zip>
# It installs the app and makes up a Claude folder with two accounts, so it refuses to run
# anywhere else. Claude itself isn't there: only a person can test the real sign-ins.
set -Eeuo pipefail

support="$HOME/Library/Application Support"
claude="$support/Claude"
chats="$claude/claude-code-sessions"
app=/Applications/ClodHopper.app
program="$app/Contents/MacOS/clodhopper"
log="$support/ClaudeAccountSwitcher/log.txt"
A=aaaaaaaa-0000-0000-0000-000000000001
B=bbbbbbbb-0000-0000-0000-000000000002
O=0a000000-0000-0000-0000-000000000000

# What these write can be read on the run's page without signing in to GitHub.
where="macOS $(sw_vers -productVersion) $(uname -m)"
line() { printf '%s' "$1" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C cut -c 1-3000; }
say() { echo "::notice title=$where::$(line "$1")"; }
bad() { trap - ERR; echo "::error title=$where::$(line "$1")"; exit 1; }
picture() { screencapture -x "$pictures/$1.png" || echo "no picture of $1"; }

# 1. What macOS says about a copy downloaded with a browser, without and with the signature
downloaded() {
  say "Gatekeeper: $(spctl --status 2>&1 || true)"
  cat > "$work/read.swift" <<'END'
import AppKit
import Vision
var all = NSRect.zero
let picture = NSImage(contentsOfFile: CommandLine.arguments[1])!.cgImage(forProposedRect: &all, context: nil, hints: nil)!
let look = VNRecognizeTextRequest()
try VNImageRequestHandler(cgImage: picture).perform([look])
print((look.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " / "))
END
  for kind in unsigned signed; do
    ditto -x -k "${!kind}" "$work/$kind"
    copy="$work/$kind/ClodHopper for Mac/ClodHopper.app"
    xattr -r -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;$(uuidgen)" "$copy"
    verdict=$(spctl --assess --type execute -vv "$copy" 2>&1 | sed "s|$work/||" || true)
    (open "$copy" || true) > "$work/open.txt" 2>&1 &
    sleep 8
    picture "opening-$kind"
    text=$(swift "$work/read.swift" "$pictures/opening-$kind.png" 2>/dev/null || echo "couldn't read the picture")
    say "downloaded, $kind: $verdict. On the screen: $text"
    killall CoreServicesUIAgent 2>/dev/null || true
    # macOS runs it from a place of its own and keeps it frozen there, so only -9 ends it.
    pkill -9 -f 'ClodHopper\.app/Contents/MacOS/clodhopper' 2>/dev/null || true
    pkill -f ClaudeAccountSwitcher/window.js 2>/dev/null || true
    sleep 1
  done
  rm -rf "$support/ClaudeAccountSwitcher"
}

# Which link opens System Settings right at "Open Anyway"? The website uses one. Only a look: it never fails.
settings() {
  trap - ERR; set +e
  found=""
  for link in PrivacySecurity.extension 'PrivacySecurity.extension?Security' 'PrivacySecurity.extension?General' 'PrivacySecurity.extension?Advanced'; do
    killall "System Settings" 2>/dev/null; sleep 2
    open "x-apple.systempreferences:com.apple.settings.$link"
    sleep 8
    name="settings-$(printf '%s' "$link" | tr -c 'A-Za-z\n' '-')"
    picture "$name"
    text=$(swift "$work/read.swift" "$pictures/$name.png" 2>/dev/null)
    case "$text" in *[Aa]nyway*) sees="shows Open Anyway" ;; *) sees="doesn't show Open Anyway" ;; esac
    found="$found[$link $sees: $(printf '%s' "$text" | cut -c 1-420)] "
  done
  # osascript can wait for a permission nobody gives, so it gets 20 seconds
  osascript -e 'tell application "System Settings" to get name of anchors of pane id "com.apple.settings.PrivacySecurity.extension"' > "$work/anchors.txt" 2>&1 &
  asked=$!; for _ in $(seq 1 20); do kill -0 $asked 2>/dev/null || break; sleep 1; done; kill $asked 2>/dev/null
  killall "System Settings" 2>/dev/null
  say "links to Privacy & Security: $found Places it knows: $(cat "$work/anchors.txt")"
}
# 2. A made-up Claude: two accounts, one chat that only the first one has
accounts() {
  talk=22222222-0000-0000-0000-000000000002
  message=33333333-0000-0000-0000-000000000003
  mkdir -p "$chats/$A/$O" "$chats/$B/$O" "$claude/Network" "$claude/Local Storage" "$HOME/.claude/projects/-tmp-test"
  echo "{\"parentUuid\":null,\"type\":\"user\",\"uuid\":\"$message\"}" > "$HOME/.claude/projects/-tmp-test/$talk.jsonl"
  printf '%s' "{\"sessionId\":\"local_s1\",\"cliSessionId\":\"$talk\",\"lastAssistantUuid\":\"$message\",\"title\":\"Test\",\"lastActivityAt\":1700000000000}" > "$chats/$A/$O/local_s1.json"
  printf '%s' "{\"oauth:tokenCache\":\"TOKEN-A\",\"lastKnownAccountUuid\":\"$A\",\"theme\":\"dark\"}" > "$claude/config.json"
  printf 'cookie-A' > "$claude/Network/Cookies"
  printf 'storage-A' > "$claude/Local Storage/x"
}

# 3. The one-line install, from this build instead of the release
installing() {
  cp "$signed" "$work/app.zip"
  sed "s|^  from=.*|  from=file://$work/app.zip|" "$here/../docs/install.sh" > "$work/install.sh"
  said=$(sh < "$work/install.sh" 2>&1) || bad "the installer stopped: $said. Running: $(pgrep -fl -i clodhopper || true)"
  echo "$said"
  [ -d "$app" ] || bad "the installer didn't put the app in Applications: $said"
  marks=$(xattr -lr "$app")
  case "$marks" in *quarantine*) bad "the installed app is marked as downloaded, so macOS would block it" ;; esac
  say "installed with one line; macOS has nothing to block. It said: $said"
}

# 4. Does its window open, and close?
window() {
  if [ ! -d "$app" ]; then ditto -x -k "$signed" "$work/again"; mv "$work/again/ClodHopper for Mac/ClodHopper.app" "$app"; fi
  if ! pgrep -qf "$program"; then open "$app" || bad "macOS didn't open the app: $(open "$app" 2>&1 || true)"; fi
  for _ in $(seq 1 40); do if [ -f "$log" ] && pgrep -qf ClaudeAccountSwitcher/window.js; then break; fi; sleep 0.5; done
  sleep 12      # it gives up on the window after 8 seconds, and uses the browser
  picture window
  wrote=$(cat "$log" 2>/dev/null || echo "no log")
  echo "$wrote"
  case "$wrote" in *"data found: true"*) ;; *) bad "the app didn't start, or didn't find Claude's folder: $wrote" ;; esac
  case "$wrote" in *"didn't load"*|*" window: "*) bad "the app's own window didn't load: $wrote" ;; esac
  pgrep -qf ClaudeAccountSwitcher/window.js || bad "the app's window isn't there: $wrote"
  case "$wrote" in *"check done"*) ;; *) bad "the page in the window didn't check the chats: $wrote" ;; esac
  say "the app opens in its own window and reads the accounts"
  pkill -f ClaudeAccountSwitcher/window.js
  for _ in $(seq 1 20); do pgrep -qf "$program" || break; sleep 0.5; done
  if pgrep -qf "$program"; then bad "the app keeps running after its window is closed"; fi
}

# 5. Sync, undo, and switch away and back, with the made-up files
run() { said=$("$program" "$@" 2>&1) || bad "$1 failed: $said"; echo "$1: $said"; }
files() {
  pkill -f ClaudeAccountSwitcher/window.js || true      # only one copy of the app can run
  pkill -f "$program" || true
  sleep 2
  run state
  run sync '{}'
  [ -f "$chats/$B/$O/local_s1.json" ] || bad "sync didn't copy the chat: $said"
  run undo '{}'
  [ ! -f "$chats/$B/$O/local_s1.json" ] || bad "undo didn't take the copy away: $said"
  [ -f "$chats/$A/$O/local_s1.json" ] || bad "undo took the first account's chat away: $said"
  run switch '{"Id":""}'
  if grep -q TOKEN-A "$claude/config.json"; then bad "the sign-in is still there after switching away"; fi
  run switch "{\"Id\":\"$A\"}"
  grep -q TOKEN-A "$claude/config.json" || bad "the sign-in didn't come back"
  grep -q dark "$claude/config.json" || bad "Claude's other settings were lost"
  [ "$(cat "$claude/Network/Cookies")" = cookie-A ] || bad "the cookies didn't come back"
  [ "$(cat "$claude/Local Storage/x")" = storage-A ] || bad "the storage didn't come back"
  say "sync, undo and switching work on made-up accounts"
}

# 6. A real update: the installed app gets a made-up 9.9.9, closes, and opens as that one
updating() {
  pkill -f ClaudeAccountSwitcher/window.js || true
  pkill -f "$program" || true
  sleep 2
  hub="$work/hub"; mkdir -p "$hub/releases/download/v9.9.9" "$hub/info"
  ditto -x -k "$signed" "$work/next"
  plist="$work/next/ClodHopper for Mac/ClodHopper.app/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string 9.9.9 "$plist"
  codesign --force --sign - "$work/next/ClodHopper for Mac/ClodHopper.app"
  file="$hub/releases/download/v9.9.9/ClodHopper.for.Mac.zip"
  ditto -c -k --norsrc --noextattr --keepParent "$work/next/ClodHopper for Mac" "$file"
  at=http://127.0.0.1:8765
  printf '{"assets":[{"name":"ClodHopper.for.Mac.zip","digest":"sha256:%s","browser_download_url":"%s"}]}' "$(shasum -a 256 "$file" | cut -d ' ' -f 1)" "$at/releases/download/v9.9.9/ClodHopper.for.Mac.zip" > "$hub/info/v9.9.9"
  cat > "$work/hub.go" <<'END'
package main

import (
	"fmt"
	"net/http"
	"os"
)

func main() {
	fmt.Println(http.ListenAndServe("127.0.0.1:8765", http.FileServer(http.Dir(os.Args[1]))))
}
END
  go build -o "$work/hub-server" "$work/hub.go"
  "$work/hub-server" "$hub" > "$work/hub.txt" 2>&1 &
  server=$!
  for _ in $(seq 1 60); do if curl -fs -m 2 -o /dev/null "$at/info/v9.9.9"; then break; fi; sleep 0.5; done
  curl -fsS -m 5 -o /dev/null "$at/info/v9.9.9" || bad "the pretend GitHub doesn't answer: $(cat "$work/hub.txt")"
  # The version is already known, so only the download is asked for.
  printf '{"Newest":"9.9.9","Asked":%s}' "$(date +%s)" > "$support/ClaudeAccountSwitcher/update.json"
  : > "$log"
  CA_GITHUB="$at" "$program" install '{}' > "$work/install.txt" 2>&1 || bad "the update failed: $(cat "$work/install.txt" "$log")"
  for _ in $(seq 1 60); do if pgrep -qf ClaudeAccountSwitcher/window.js; then break; fi; sleep 0.5; done
  sleep 5
  kill "$server" || true
  picture updated
  wrote=$(cat "$log"); echo "$wrote"
  now=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
  [ "$now" = 9.9.9 ] || bad "the app wasn't replaced, it's still $now: $wrote"
  codesign --verify --strict "$app" || bad "the updated app isn't whole"
  pgrep -qf "$program" || bad "the updated app didn't open: $wrote"
  left=$(find /Applications -maxdepth 1 -name '.clodhopper.*')
  [ -z "$left" ] || bad "the update left something behind: $left"
  say "an update replaces the app, and the new one opens"
}

if [ -z "${GITHUB_ACTIONS:-}" ]; then echo "Only for GitHub's Macs."; exit 1; fi
# Each part runs on its own, so one that fails doesn't hide what the others say.
if [ "$1" = part ]; then
  part=$2
  trap 'bad "$part stopped at line $LINENO: $BASH_COMMAND"' ERR
  "$part"
  exit 0
fi
if [ -e "$claude" ]; then echo "Claude's folder is already there."; exit 1; fi
here="$(cd "$(dirname "$0")" && pwd)"
signed="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
unsigned="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
pictures="$PWD/pictures"; mkdir -p "$pictures"
work=$(mktemp -d)
export here signed unsigned pictures work
failed=0
for each in downloaded settings accounts installing window files updating; do
  echo "== $each"
  bash "$here/Test-Mac.sh" part "$each" || failed=1
done
exit $failed
