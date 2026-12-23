#!/bin/sh
# Installs ClodHopper for Mac, or updates it. Paste this into Terminal:
#   curl -fsSL https://raw.githubusercontent.com/SalamunKawlam/ClodHopper/main/docs/install.sh | sh
#
# It asks for no password and changes no security setting. What this does:
#   1. downloads the app from the newest release on GitHub
#   2. puts it in Applications (or in Applications in your own folder), and opens it
# To remove it, delete the app.
set -eu

fail() { echo "ClodHopper was not installed: $1" >&2; exit 1; }

main() {
  from=https://github.com/SalamunKawlam/ClodHopper/releases/latest/download/ClodHopper.for.Mac.zip
  [ "$(uname -s)" = Darwin ] || fail "this is the Mac version. For Windows, see https://github.com/SalamunKawlam/ClodHopper"
  if pgrep -qf 'ClodHopper\.app/Contents/MacOS/clodhopper'; then fail "it is open. Quit it, then run this again."; fi

  to=/Applications
  if [ ! -w "$to" ] || { [ -e "$to/ClodHopper.app" ] && [ ! -w "$to/ClodHopper.app" ]; }; then
    to="$HOME/Applications"
    mkdir -p "$to"
  fi
  tmp=$(mktemp -d "$to/.clodhopper.XXXXXX")      # in the same place, so moving it is one step
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading ClodHopper..."
  curl -fsSL -o "$tmp/app.zip" "$from" || fail "the download didn't work. Please try again."
  ditto -x -k "$tmp/app.zip" "$tmp/new" || fail "the download is not complete. Please try again."
  app="$tmp/new/ClodHopper for Mac/ClodHopper.app"
  [ -x "$app/Contents/MacOS/clodhopper" ] || fail "the download is not complete. Please try again."

  # The version before stays until the new one is in its place.
  if [ -e "$to/ClodHopper.app" ]; then mv "$to/ClodHopper.app" "$tmp/old.app"; fi
  if ! mv "$app" "$to/ClodHopper.app"; then
    if [ -e "$tmp/old.app" ]; then mv "$tmp/old.app" "$to/ClodHopper.app"; fi
    fail "it couldn't be put in $to."
  fi
  # macOS can need a moment before it knows the new app.
  if open "$to/ClodHopper.app" 2>/dev/null || { sleep 3; open "$to/ClodHopper.app"; }; then
    echo "Done. ClodHopper is opening. From now on it is in $to."
  else
    echo "Done. ClodHopper is in $to. Open it from there."
  fi
}

main
