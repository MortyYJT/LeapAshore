#!/bin/bash
# Build a relocatable MiniSkydive runtime for the host Mac. Never use the user's
# Python installation, Skydive config, caches, or sibling checkouts.
set -euo pipefail
umask 022
dest=${1:?Expected a new runtime directory inside the staged bundle}
if [[ "$dest" != --prepare-kit && ( -e "$dest" || -L "$dest" ) ]]; then
    echo 'Refusing to overwrite an existing runtime' >&2
    exit 2
fi
src=$(cd "$(dirname "$0")" && pwd)
cache="$src/.build"
mkdir -p "$cache"
stage=$(mktemp -d "$cache/stage.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
arch=$(uname -m)
case "$arch" in
    arm64) triple=aarch64; python_sha=608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255 ;;
    x86_64) triple=x86_64; python_sha=c6383b7e07bfda82bde259e716b1a66b57e794601bc883c4a60a14d5685fa995 ;;
    *) echo 'Expected an Apple Silicon or Intel Mac' >&2; exit 2 ;;
esac
python_archive="cpython-3.12.16+20261215-$triple-apple-darwin-install_only_stripped.tar.gz"
revision=534249bbfd4bccb3e56d906384c21806aca17037
archive="MiniSkydive-$revision.tar.gz"
source_sha=009669c40f0fe194c6285ee7c6ee887d1ead4a46f2d1209d94a87f84444b902d

# GUI-launched shells can lack proxy variables. Honor explicit environment
# settings first, otherwise use the Mac's configured static HTTPS proxy.
if [[ -z "${HTTPS_PROXY:-}${https_proxy:-}${ALL_PROXY:-}${all_proxy:-}" ]]; then
    system_proxy=$(/usr/sbin/scutil --proxy | awk '
        $1 == "HTTPSEnable" {on = $3}
        $1 == "HTTPSProxy" {host = $3}
        $1 == "HTTPSPort" {port = $3}
        END {
            if (on != 1 || port !~ /^[0-9]+$/ || port < 1 || port > 65535) exit
            if (host ~ /^[0-9a-fA-F:]+$/ && index(host, ":")) host = "[" host "]"
            else if (host !~ /^[0-9a-zA-Z._-]+$/) exit
            print "http://" host ":" port
        }')
    if [[ -n "$system_proxy" ]]; then export HTTPS_PROXY="$system_proxy"; fi
fi

digest() { shasum -a 256 "$1" | awk '{print $1}'; }
fetch_checked() {
    local name=$1 expected=$2 url=$3
    if [[ -f "$cache/$name" && "$(digest "$cache/$name")" == "$expected" ]]; then return; fi
    curl --disable --proto '=https' --proto-redir '=https' --fail --location --silent --show-error \
        --connect-timeout 15 --max-time 240 --retry 2 -o "$stage/$name" "$url"
    if [[ "$(digest "$stage/$name")" != "$expected" ]]; then
        echo "Unexpected checksum for $name" >&2
        exit 1
    fi
    mv "$stage/$name" "$cache/$name"
}
fetch_checked "$archive" "$source_sha" "https://codeload.github.com/MiG-NJU/MiniSkydive/tar.gz/$revision"
if [[ "$dest" == --prepare-kit ]]; then
    # Build the native executor from exactly the same verified source as the brain.
    kit="MiniSkydive-$revision/app/Sources/MiniSkydiveKit"
    tar -xzf "$cache/$archive" -C "$stage" "$kit/Core/MiniSkydiveTypes.swift" "$kit/Input/QuartzActionExecutor.swift"
    mkdir -p "$cache/MiniSkydiveKit"
    for file in "$stage/$kit"/{Core/MiniSkydiveTypes,Input/QuartzActionExecutor}.swift; do
        target="$cache/MiniSkydiveKit/${file##*/}"
        cmp -s "$file" "$target" || mv -f "$file" "$target"
    done
    exit
fi
fetch_checked "$python_archive" "$python_sha" \
    "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/$python_archive"

# The interpreter is statically linked. Exclude headers, Tk, and host CLI wrappers.
tar -xzf "$cache/$python_archive" -C "$stage" python/bin/python3.12 python/lib/python3.12
runtime="$stage/python"
py="$runtime/bin/python3"
mv "$runtime/bin/python3.12" "$py"
lib="$runtime/lib/python3.12"
site="$lib/site-packages"
lock="$src/requirements.lock"
wheels="$cache/wheels-$arch-$(digest "$lock")"
export PIP_CONFIG_FILE=/dev/null
pip_cmd=("$py" -I -B -m pip --isolated --disable-pip-version-check --no-cache-dir)
if [[ ! -d "$wheels" ]]; then
    "${pip_cmd[@]}" download -q --index-url https://pypi.org/simple --only-binary=:all: \
        --platform "macosx_14_0_$arch" --require-hashes -r "$lock" --dest "$stage/wheels"
    if [[ ! -d "$wheels" ]]; then mv "$stage/wheels" "$wheels"; fi
fi
"${pip_cmd[@]}" install -q --no-compile --no-index --only-binary=:all: \
    --find-links "$wheels" --require-hashes -r "$lock"
rm -rf "$site"/pip "$site"/pip-*.dist-info "$lib"/{config-*,ensurepip,idlelib,lib2to3,test,tkinter,turtledemo} \
    "$lib"/lib-dynload/_tkinter.* "$runtime/share"
find "$runtime/bin" -type f ! -name python3 -delete
find "$lib" -type d \( -name tests -o -name __pycache__ \) -prune -exec rm -rf {} +
find "$lib" -type f \( -name '*.pyc' -o -name '*.a' \) -delete

# Unmodified upstream modules reachable from skydive_agent.agent. No separate
# app, HTTP/API server entry points, config, pretrained weights, or CLI scripts.
# This pinned upstream archive has one root LICENSE and no NOTICE.
prefix="MiniSkydive-$revision"
tar -xzf "$cache/$archive" -C "$stage" "$prefix/LICENSE" "$prefix/src/skydive_agent"
pkg="$stage/$prefix/src/skydive_agent"
mkdir "$site/skydive_agent"
cp -R "$pkg"/{__init__.py,types.py,config.py,actions,agent,audio,context,llm} "$site/skydive_agent/"
cp "$stage/$prefix/LICENSE" "$runtime/MiniSkydive-LICENSE"
cp "$lock" "$runtime/"
cp "$src/bridge.py" "$src/watch_codex.py" "$runtime/"
cp "$src/leap_skydive.py" "$site/"
cat > "$runtime/Sources.txt" <<EOF
https://github.com/MiG-NJU/MiniSkydive/tree/$revision (Apache-2.0)
$source_sha  $archive
https://github.com/astral-sh/python-build-standalone/releases/tag/20261215
$python_sha  $python_archive
https://pypi.org/ (wheel licenses in lib/python3.12/site-packages)
$(digest "$lock")  requirements.lock
MiniSkydive 0.2.1: MiniSkydive-LICENSE (unmodified Python modules and Swift MiniSkydiveKit types + QuartzActionExecutor)
CPython 3.12.16: lib/python3.12/LICENSE.txt
EOF

# Verify every native object before signing the containing application.
find "$runtime" -type f \( -name '*.so' -o -name '*.dylib' -o -path "$py" \) -print0 > "$stage/native"
xargs -0 otool -L < "$stage/native" > "$stage/links"
if grep -E '^[[:space:]]+/(Users|opt|usr/local|Library/Frameworks)/' "$stage/links"; then
    echo 'Non-relocatable Python dependency' >&2
    exit 1
fi
xargs -0 -P 4 -n 1 bash -ec '
    lipo "$1" -verify_arch "$0"
    codesign --force --sign - --timestamp=none "$1" 2>/dev/null || { echo "Signing failed: $1" >&2; exit 1; }
    codesign --verify --strict "$1"
' "$arch" < "$stage/native"
"$py" -I -B - "$revision" <<'PY'
import runpy
import sys
from pathlib import Path

import skydive_agent

root = Path(sys.prefix)
lib = root / "lib/python3.12"
bridge = runpy.run_path(str(root / "bridge.py"))
runpy.run_path(str(root / "watch_codex.py"))
if bridge["UPSTREAM"] != sys.argv[1] or skydive_agent.__version__ != "0.2.1":
    sys.exit("MiniSkydive revision mismatch")
for path in [root / "MiniSkydive-LICENSE", lib / "LICENSE.txt"]:
    if not path.is_file() or not path.stat().st_size:
        sys.exit(f"Missing runtime license: {path.name}")
for package in (lib / "site-packages").glob("*.dist-info"):
    if not any(p.is_file() and p.stat().st_size for p in (package / "licenses").rglob("*")):
        sys.exit(f"Missing wheel license: {package.name}")
PY
mv "$runtime" "$dest"
echo "Bundled MiniSkydive $revision and CPython 3.12.16 ($arch)"
