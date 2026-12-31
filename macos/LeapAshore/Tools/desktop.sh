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
bash "$pkg/SkydiveRuntime/build.sh" --prepare-kit
args=(--package-path "$pkg" --scratch-path "$work/build" -c release)
if [[ "$action" == test ]]; then args+=(-Xswiftc -DLEAP_UI_TEST); fi
swift build "${args[@]}" --product LeapAshoreDesktop -j 6
location=$(swift build "${args[@]}" --show-bin-path)
cp "$location/LeapAshoreDesktop" "$bin/"
if [[ "$action" != test ]]; then
    # SwiftPM's release symbol table references build-machine file paths.
    if codesign --display "$bin/LeapAshoreDesktop" 2>/dev/null; then
        codesign --remove-signature "$bin/LeapAshoreDesktop"
    fi
    strip -S -x "$bin/LeapAshoreDesktop"
    if grep -aqF -- "$HOME/" "$bin/LeapAshoreDesktop"; then
        echo "The native executable still contains paths from the build machine" >&2
        exit 1
    fi
fi
bash "$pkg/SkydiveRuntime/build.sh" "$res/SkydiveRuntime"
plutil -insert LeapMiniSkydiveRevision -string "$(sed -n '1s@.*/@@p' "$res/SkydiveRuntime/Sources.txt" | cut -d' ' -f1)" "$info"
plutil -lint "$info"
chmod -R a+rX "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Verified LeapAshore $(plutil -extract CFBundleShortVersionString raw "$info") ($revision)"
if [[ "$action" == test ]]; then
    "$res/SkydiveRuntime/bin/python3" -IB "$pkg/SkydiveRuntime/tests/test_bridge.py"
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
python3 -IB "$pkg/Tools/install-bundle.py" "$app" "$target"
codesign --verify --strict "$target"
