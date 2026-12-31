#!/bin/bash
# Build a drag-install image, or verify/install a particular previously built image.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../../.."
work="$PWD/.build/mac"
tools="$PWD/macos/LeapAshore/Tools"
mkdir -p "$work"
stage=$(mktemp -d "$work/image.XXXXXX")
mount="$stage/mounted"
attached=false
cleanup() {
    if $attached; then
        hdiutil detach "$mount" -quiet || { echo "Eject $mount before removing $stage" >&2; return 1; }
    fi
    rm -r -- "$stage"
}
trap cleanup EXIT
arch=$(uname -m)
read_key() { plutil -extract "$2" raw "$1/Contents/Info.plist"; }
digest() { shasum -a 256 "$1" | awk '{print $1}'; }
inspect() {
    local app="$1" bin runtime revision upstream
    bin="$app/Contents/MacOS/LeapAshoreDesktop"
    runtime="$app/Contents/Resources/SkydiveRuntime"
    [[ -d "$app" && ! -L "$app" && -f "$bin" && ! -L "$bin" ]]
    codesign --verify --deep --strict "$app"
    [[ "$(read_key "$app" CFBundleIdentifier)" == site.mortyyjt.leapashore.desktop ]]
    [[ "$(read_key "$app" CFBundleExecutable)" == LeapAshoreDesktop ]]
    revision=$(read_key "$app" LeapSourceRevision)
    upstream=$(read_key "$app" LeapMiniSkydiveRevision)
    [[ "$upstream" =~ ^[0-9a-f]{40}$ && "$revision" =~ ^([0-9a-f]{12}(-dirty)?|source)$ ]]
    grep -qF "MiniSkydive/tree/$upstream " "$runtime/Sources.txt"
    [[ "$(lipo -archs "$bin")" == "$arch" && "$(lipo -archs "$runtime/bin/python3")" == "$arch" ]]
    if grep -aqE -- '--verify-desktop|LEAP_LIVE_FORM|LEAP_TEST_PORT' "$bin"; then
        echo 'Test entry found in distribution' >&2
        exit 1
    fi
    "$runtime/bin/python3" -IB -c 'from skydive_agent.agent import SkyDiveRuntime; import leap_skydive'
    printf 'Verified %s (%s), %s, %s, upstream %s\n' "$(read_key "$app" CFBundleShortVersionString)" \
        "$(read_key "$app" CFBundleVersion)" "$revision" "$arch" "$upstream"
}
action=${1:-create}
case "$action" in
    create)
        app="$work/LeapAshore.app"
        inspect "$app"
        version=$(read_key "$app" CFBundleShortVersionString)
        [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
        name="LeapAshore-$version-$(read_key "$app" LeapSourceRevision)-$arch.dmg"
        image="$stage/$name"
        mkdir "$stage/root"
        ditto --noextattr --noqtn "$app" "$stage/root/LeapAshore.app"
        ln -s /Applications "$stage/root/Applications"
        chmod 755 "$stage/root"
        hdiutil create -quiet -volname LeapAshore -fs HFS+ -format UDZO -srcfolder "$stage/root" "$image"
        ;;
    verify|install)
        image=${DMG:?Provide DMG and SHA256}
        [[ -f "$image" && ! -L "$image" && "${SHA256:-}" =~ ^[a-f0-9]{64}$ && "$(digest "$image")" == "$SHA256" ]] || {
            echo 'Missing image or SHA-256 mismatch' >&2
            exit 1
        }
        ;;
    *) echo 'Expected create, verify or install' >&2; exit 2 ;;
esac
hdiutil verify -quiet "$image"
mkdir "$mount"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image"
attached=true
mounted="$mount/LeapAshore.app"
inspect "$mounted"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
if [[ "$action" == create ]]; then
    mv "$image" "$work/$name"
    (cd "$work" && shasum -a 256 "$name" | tee "$name.sha256")
elif [[ "$action" == install ]]; then
    [[ "$(read_key "$mounted" LeapSourceRevision)" == "$(git rev-parse --short=12 HEAD)" ]] || {
        echo 'Install requires an image of this exact clean source revision.' >&2
        exit 1
    }
    if pgrep -x LeapAshoreDesktop >/dev/null; then
        echo 'Quit LeapAshore before replacing it.' >&2
        exit 1
    fi
    target="$HOME/Desktop/LeapAshore.app"
    ditto "$mounted" "$stage/LeapAshore.app"
    inspect "$stage/LeapAshore.app"
    python3 -IB "$tools/install-bundle.py" "$stage/LeapAshore.app" "$target"
    inspect "$target"
fi
