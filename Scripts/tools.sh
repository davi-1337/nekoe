#!/bin/bash
# Common setup for a source checkout. No administrator privileges.
set -euo pipefail
umask 022
export PYTHONDONTWRITEBYTECODE=1
export UV_NO_PROGRESS=1
export UV_NO_CONFIG=1

fail() { printf '%s\n' "$*" >&2; exit 1; }

check_mac() {
  [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail "Nekoe needs Apple Silicon macOS. Exit Rosetta if enabled."
  [[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]] || fail "Nekoe needs macOS 14 or newer."
  xcode-select -p >/dev/null 2>&1 || fail "Install Apple’s developer tools with xcode-select --install, then try again."
  local version
  version="$(xcrun swiftc --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+\.[0-9]+).*$/\1/p' | head -1)"
  if ! awk -v v="$version" 'BEGIN { split(v,s,"."); exit !(s[1]>6 || (s[1]==6 && s[2]>=2)) }'; then
    fail "Update Command Line Tools to Swift 6.2 or newer."
  fi
}

use_uv() {
  local name="uv-aarch64-apple-darwin" archive binary
  if command -v uv >/dev/null 2>&1; then
    UV="$(command -v uv)"
    return
  fi
  binary="$ROOT/.build/tools/$name/uv"
  if [[ ! -x "$binary" ]]; then
    [[ "$OFFLINE" != 1 ]] || fail "uv is missing in offline mode."
    mkdir -p "$ROOT/.build/tools"
    archive="$ROOT/.build/tools/$name.tar.gz"
    printf 'Preparing uv 0.13.13 inside .build/tools…\n'
    curl --fail --location --proto '=https' --proto-redir '=https' --retry 3 \
      "https://github.com/astral-sh/uv/releases/download/0.13.13/$name.tar.gz" -o "$archive"
    [[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == 9e859ab62a9ad9a37ad8f33bb6982fd1529f1d6cd166355b77eb30fec703a5e5 ]] \
       || fail "uv archive failed SHA-256 verification."
    tar -xzf "$archive" -C "$ROOT/.build/tools" "$name/uv"
  fi
  UV="$binary"
}

engine_version() {
  (cd "$ROOT/Engine" && shasum -a 256 ./*.py weights.json pyproject.toml uv.lock | shasum -a 256 | cut -c1-20)
}

setup_engine() {
  local dir="$1"
  shift
  use_uv
  (
    cd "$dir"
    unset VIRTUAL_ENV PYTHONPATH PYTHONHOME
    export UV_PROJECT_ENVIRONMENT="$dir/.venv" PYTHONNOUSERSITE=1
    if [[ "$OFFLINE" == 1 ]]; then export UV_OFFLINE=1; set -- --offline "$@"; fi
    "$UV" sync --locked --no-dev --python 3.12
    .venv/bin/python -B -s worker.py prepare "$@"
  )
}

build_app() {
  local mode="$1" revision="$2"
  local build="$ROOT/.build/$mode" bundle="$ROOT/.build/$mode/Nekoe.app"
  local stamp flags tmp plist
  flags=(-O)
  [[ "$mode" == debug ]] && flags=(-DDEBUG -Onone -g)
  mkdir -p "$build"
  stamp="$( (shasum -a 256 Sources/*.swift Resources/* Scripts/{tools.sh,Artwork.swift} LICENSE NOTICE
             printf '%s %s\n' "$mode" "$revision"; xcrun swiftc --version 2>&1) | shasum -a 256 | awk '{print $1}')"
  if [[ -f "$build/stamp" && "$(cat "$build/stamp")" == "$stamp" ]] &&
     codesign --verify --strict "$bundle" 2>/dev/null; then return; fi
  tmp="$(mktemp -d "$build/assembly.XXXXXX")"
  local contents="$tmp/Nekoe.app/Contents"
  mkdir -p "$contents/MacOS" "$contents/Resources/pt-BR.lproj"
  plist="$contents/Info.plist"
  cp Resources/Info.plist "$plist"
  cp Resources/pt-BR.lproj.strings "$contents/Resources/pt-BR.lproj/InfoPlist.strings"
  cp LICENSE NOTICE "$contents/Resources/"
  plutil -insert NekoeEngineRevision -string "$revision" "$plist"
  if [[ "$mode" == debug ]]; then
    plutil -replace CFBundleIdentifier -string io.github.davi-1337.nekoe.debug "$plist"
    plutil -replace CFBundleDisplayName -string "Nekoe Debug" "$plist"
  fi
  printf 'Building Nekoe (%s)…\n' "$mode"
  xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library \
      Sources/PixelArt.swift Sources/Rooftop.swift Scripts/Artwork.swift -o "$tmp/draw"
  "$tmp/draw" "$tmp/Nekoe.iconset"
  iconutil -c icns "$tmp/Nekoe.iconset" -o "$contents/Resources/Nekoe.icns"
  xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library \
      "${flags[@]}" Sources/*.swift -o "$contents/MacOS/Nekoe"
  if [[ -d "$contents/MacOS/Nekoe.dSYM" ]]; then
    mv "$contents/MacOS/Nekoe.dSYM" "$tmp/Nekoe.dSYM"
  fi
  codesign --force --sign - "$tmp/Nekoe.app"
  codesign --verify --strict "$tmp/Nekoe.app"
  if [[ -d "$bundle" ]]; then mv "$bundle" "$tmp/previous.app"; fi
  mv "$tmp/Nekoe.app" "$bundle"
  printf '%s\n' "$stamp" > "$build/stamp"
  rm -rf "$tmp"
}
