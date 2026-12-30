#!/bin/bash
# One app and one product identity. A test run never installs an application.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../../.."
root="$PWD"
pkg="$root/macos/LeapAshore"
work="$root/.build/mac"
action="${1:-build}"
case "$action" in build|test|install) ;; *) echo 'Expected build, test or install' >&2; exit 2;; esac
mkdir -p "$work"
stage=$(mktemp -d "$work/stage.XXXXXX")
trap 'rm -r -- "$stage"' EXIT
app="$stage/LeapAshore.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
node shared/rules.mjs "$res/Rules.js"
python3 -IB "$pkg/Tools/desktop-assets.py" "$root/web" "$res"
info="$app/Contents/Info.plist"
cp "$pkg/Desktop/Info.plist" "$info"
revision=$(git rev-parse --short=12 HEAD 2>/dev/null || echo source)
if [[ "$revision" != source ]] && [[ -n "$(git status --porcelain -- macos shared web)" ]]; then
    revision="$revision-dirty"
fi
plutil -insert LeapSourceRevision -string "$revision" "$info"
swift "$pkg/Tools/icon.swift" "$stage/LeapAshore.iconset"
iconutil -c icns -o "$res/AppIcon.icns" "$stage/LeapAshore.iconset"
args=(--package-path "$pkg" --scratch-path "$work/build" -c release)
if [[ "$action" == test ]]; then args+=(-Xswiftc -DLEAP_UI_TEST); fi
swift build "${args[@]}" --product LeapAshoreDesktop -j 6
location=$(swift build "${args[@]}" --show-bin-path)
cp "$location/LeapAshoreDesktop" "$bin/"
plutil -lint "$info"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Verified LeapAshore $(plutil -extract CFBundleShortVersionString raw "$info") ($revision)"
if [[ "$action" == test ]]; then
    mkdir "$stage/qa"
    LEAP_QA="$stage/qa" "$bin/LeapAshoreDesktop" --verify-desktop
    LEAP_TEST_BUNDLE="$res" api/.venv/bin/python -IB api/tests/clients.py mac
    exit
fi
if grep -aq -- '--verify-desktop' "$bin/LeapAshoreDesktop"; then
    echo 'Window checks must only be compiled for mac-test' >&2
    exit 1
fi
target="$work/LeapAshore.app"
if [[ "$action" == install ]]; then
    target="$HOME/Desktop/LeapAshore.app"
    if pgrep -x LeapAshoreDesktop >/dev/null; then
        echo 'Quit LeapAshore before replacing it.' >&2
        exit 1
    fi
fi
# Swap completed bundles atomically on the same volume. On failure keep the old target.
python3 -IB - "$app" "$target" <<'PY'
import ctypes, os, plistlib, sys
from pathlib import Path
app, target = map(Path, sys.argv[1:])
if target.is_symlink():
    sys.exit("Refusing to replace a symlink")
if target.exists():
    info = plistlib.loads((target/'Contents/Info.plist').read_bytes())
    if info.get('CFBundleIdentifier') != 'site.mortyyjt.leapashore.desktop':
        sys.exit("Another application occupies this location")
    libc = ctypes.CDLL(None, use_errno=True)
    # Darwin renamex_np(..., RENAME_SWAP).
    if libc.renamex_np(os.fsencode(app), os.fsencode(target), 2):
        raise OSError(ctypes.get_errno(), "Cannot swap app bundles")
else:
    app.rename(target)
print(target)
PY
codesign --verify --strict "$target"
