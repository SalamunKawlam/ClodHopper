#!/bin/bash
# Signs the app in "ClodHopper for Mac.zip" (made by Build-Mac.ps1). Needs a Mac:
#   bash mac/Sign-Mac.sh "dist/ClodHopper for Mac.zip"
#
# This is the free kind of signature. It isn't Apple's approval, so macOS still asks about
# the app the first time. But it covers the whole app: without one, only the program inside
# is signed, and macOS can call a downloaded copy damaged, with no button to open it anyway.
set -euo pipefail

zip="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ditto -x -k "$zip" "$work/in"
folder="$work/in/ClodHopper for Mac"
codesign --force --sign - "$folder/ClodHopper.app"
ditto -c -k --norsrc --noextattr --keepParent "$folder" "$work/out.zip"

# What people will unzip must still be whole.
ditto -x -k "$work/out.zip" "$work/check"
codesign --verify --strict --verbose=2 "$work/check/ClodHopper for Mac/ClodHopper.app"
mv "$work/out.zip" "$zip"
echo "Signed $zip"
