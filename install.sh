#!/bin/bash
# Installs only on an explicit ./install.sh. ./debug.sh stays in the checkout.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
source Scripts/tools.sh
OFFLINE=0
CHECK=0
OPEN=1
for arg in "$@"; do
  case "$arg" in
    --check) CHECK=1 ;;
    --offline) OFFLINE=1 ;;
    --no-open) OPEN=0 ;;
    *) fail "Usage: ./install.sh [--check] [--offline] [--no-open]" ;;
  esac
done
check_mac
revision="$(engine_version)"
target="$HOME/Applications/Nekoe.app"
engine="$HOME/Library/Application Support/Nekoe/Engines/$revision"
if [[ -L "$target" || -L "$engine" ]]; then
  fail "The destination is a symbolic link. Choose a regular application directory."
fi
if [[ -e "$target" ]]; then
  current="$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$current" == io.github.davi-1337.nekoe ]] || fail "An unrelated app occupies $target."
fi
if [[ "$CHECK" == 1 ]]; then
  plutil -lint Resources/Info.plist Resources/pt-BR.lproj.strings
  xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library -typecheck Sources/*.swift
  printf 'Ready to build. Destination would be %s\n' "$target"
  exit 0
fi
if pgrep -x -u "$(id -u)" Nekoe >/dev/null; then
  fail "Quit the running Nekoe with ⌘J before installing."
fi
mkdir -p "$HOME/Applications" "$engine"
cp Engine/*.py Engine/pyproject.toml Engine/uv.lock Engine/weights.json "$engine/"
setup_engine "$engine" --materialize
build_app release "$revision"
stage="$(mktemp -d "$HOME/Applications/.nekoe.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$ROOT/.build/release/Nekoe.app" "$stage/Nekoe.app"
codesign --verify --strict "$stage/Nekoe.app"
if [[ -d "$target" ]]; then mv "$target" "$stage/previous.app"; fi
if ! mv "$stage/Nekoe.app" "$target"; then
  if [[ -d "$stage/previous.app" ]]; then
    trap - EXIT
    mv "$stage/previous.app" "$target" || fail "Previous app retained in $stage"
  fi
  fail "Could not move Nekoe into Applications."
fi
printf 'Installed %s\nClick the tabby in the menu bar. Press ⌘J to quit.\n' "$target"
if [[ "$OPEN" == 1 ]]; then open "$target"; fi
