#!/bin/bash
# Tries the signed app on one of GitHub's Macs (see .github/workflows/build.yml):
#   bash mac/Test-Mac.sh <signed zip> <unsigned zip>
# It installs the app and makes up a Claude folder with two accounts, so it refuses to run
# anywhere else. Claude itself isn't there: only a person can test the real sign-ins.
set -euo pipefail

support="$HOME/Library/Application Support"
if [ -z "${GITHUB_ACTIONS:-}" ] || [ -e "$support/Claude" ]; then echo "Only for GitHub's Macs."; exit 1; fi
here="$(cd "$(dirname "$0")" && pwd)"
signed="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
unsigned="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
pictures="$PWD/pictures"; mkdir -p "$pictures"
work=$(mktemp -d)

# Notices can be read on the run's page without signing in to GitHub.
say() { echo "::notice title=macOS $(sw_vers -productVersion) $(uname -m)::$1"; }
bad() { echo "::error title=macOS $(sw_vers -productVersion) $(uname -m)::$1"; exit 1; }
picture() { screencapture -x "$pictures/$1.png" || echo "no picture of $1"; }

# 1. What macOS says about a copy downloaded with a browser, without and with the signature
say "Gatekeeper: $(spctl --status 2>&1 || true)"
for kind in unsigned signed; do
  ditto -x -k "${!kind}" "$work/$kind"
  app="$work/$kind/ClodHopper for Mac/ClodHopper.app"
  xattr -r -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;$(uuidgen)" "$app"
  verdict=$(spctl --assess --type execute -vv "$app" 2>&1 | sed "s|$work/||" | tr '\n' ' ' || true)
  say "downloaded, $kind: $verdict"
  (open "$app" || true) > "$work/open.txt" 2>&1 &
  sleep 8
  picture "opening-$kind"
  killall CoreServicesUIAgent 2>/dev/null || true
  pkill -f "$work/$kind" 2>/dev/null || true
  pkill -f ClaudeAccountSwitcher/window.js 2>/dev/null || true
  sleep 1
done
rm -rf "$support/ClaudeAccountSwitcher"

# 2. A made-up Claude: two accounts, one chat that only the first one has
A=aaaaaaaa-0000-0000-0000-000000000001
B=bbbbbbbb-0000-0000-0000-000000000002
O=0a000000-0000-0000-0000-000000000000
talk=22222222-0000-0000-0000-000000000002
message=33333333-0000-0000-0000-000000000003
claude="$support/Claude"
chats="$claude/claude-code-sessions"
mkdir -p "$chats/$A/$O" "$chats/$B/$O" "$claude/Network" "$claude/Local Storage" "$HOME/.claude/projects/-tmp-test"
echo "{\"parentUuid\":null,\"type\":\"user\",\"uuid\":\"$message\"}" > "$HOME/.claude/projects/-tmp-test/$talk.jsonl"
printf '%s' "{\"sessionId\":\"local_s1\",\"cliSessionId\":\"$talk\",\"lastAssistantUuid\":\"$message\",\"title\":\"Test\",\"lastActivityAt\":1700000000000}" > "$chats/$A/$O/local_s1.json"
printf '%s' "{\"oauth:tokenCache\":\"TOKEN-A\",\"lastKnownAccountUuid\":\"$A\",\"theme\":\"dark\"}" > "$claude/config.json"
printf 'cookie-A' > "$claude/Network/Cookies"
printf 'storage-A' > "$claude/Local Storage/x"

# 3. The one-line install, from this build instead of the release
cp "$signed" "$work/app.zip"
sed "s|^  from=.*|  from=file://$work/app.zip|" "$here/../docs/install.sh" | sh
app=/Applications/ClodHopper.app
[ -d "$app" ] || bad "the installer didn't put the app in Applications"
if xattr -lr "$app" | grep -q quarantine; then bad "the installed app is marked as downloaded, so macOS would block it"; fi
say "installed with one line; macOS has nothing to block"

# 4. Does its window open, and close?
log="$support/ClaudeAccountSwitcher/log.txt"
for _ in $(seq 1 40); do if [ -f "$log" ] && pgrep -qf ClaudeAccountSwitcher/window.js; then break; fi; sleep 0.5; done
sleep 12      # it gives up on the window after 8 seconds, and uses the browser
picture window
cat "$log" || true
grep -q 'data found: true' "$log" || bad "the app didn't start, or didn't find Claude's folder"
if grep -Eq "didn't load|^[^ ]+ [^ ]+ window: " "$log"; then bad "the app's own window didn't load"; fi
pgrep -qf ClaudeAccountSwitcher/window.js || bad "the app's window isn't there"
grep -q 'check done' "$log" || bad "the page in the window didn't check the chats"
say "the app opens in its own window and reads the accounts"
pkill -f ClaudeAccountSwitcher/window.js
for _ in $(seq 1 20); do pgrep -qf "$app/Contents/MacOS/clodhopper" || break; sleep 0.5; done
if pgrep -qf "$app/Contents/MacOS/clodhopper"; then bad "the app keeps running after its window is closed"; fi

# 5. Sync, undo, and switch away and back, with the made-up files
run() { "$app/Contents/MacOS/clodhopper" "$@" || bad "$1 failed"; }
run state
run sync '{}'
[ -f "$chats/$B/$O/local_s1.json" ] || bad "sync didn't copy the chat"
run undo '{}'
[ ! -f "$chats/$B/$O/local_s1.json" ] || bad "undo didn't take the copy away"
[ -f "$chats/$A/$O/local_s1.json" ] || bad "undo took the first account's chat away"
run switch '{"Id":""}'
if grep -q TOKEN-A "$claude/config.json"; then bad "the sign-in is still there after switching away"; fi
run switch "{\"Id\":\"$A\"}"
grep -q TOKEN-A "$claude/config.json" || bad "the sign-in didn't come back"
grep -q dark "$claude/config.json" || bad "Claude's other settings were lost"
[ "$(cat "$claude/Network/Cookies")" = cookie-A ] || bad "the cookies didn't come back"
[ "$(cat "$claude/Local Storage/x")" = storage-A ] || bad "the storage didn't come back"
say "sync, undo and switching work on made-up accounts"
