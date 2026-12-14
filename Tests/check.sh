#!/bin/bash
# The default suite uses synthetic input only. No global keys or microphone.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
source Scripts/tools.sh
OFFLINE=0
REAL=0
for flag in "$@"; do
  case "$flag" in
    --offline) OFFLINE=1 ;;
    --real) REAL=1 ;;
    *) fail "Usage: Tests/check.sh [--offline] [--real]" ;;
  esac
done
check_mac
use_uv
out="$ROOT/.build/tests"
mkdir -p "$out"
swift_flags=(-swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors -parse-as-library)
for script in debug.sh install.sh Scripts/*.sh Tests/*.sh; do bash -n "$script"; done
plutil -lint Resources/Info.plist Resources/pt-BR.lproj.strings
xcrun swiftc "${swift_flags[@]}" -DDEBUG -typecheck Sources/*.swift
xcrun swiftc "${swift_flags[@]}" -typecheck Sources/*.swift
test_swift() {
  local name="$1"
  shift
  xcrun swiftc "${swift_flags[@]}" "$@" "Tests/$name.swift" -o "$out/$name"
  "$out/$name"
}
test_swift CaptureChecks Sources/{Hotkeys,Microphone}.swift
test_swift InsertionChecks Sources/Insertion.swift
test_swift DictationChecks Sources/{Dictation,Engine}.swift
if [[ "$OFFLINE" == 1 ]]; then export UV_OFFLINE=1; fi
if [[ "$REAL" == 1 ]]; then
  setup_engine "$ROOT/Engine"
  export NEKOE_REAL_TEST=1
  test_swift WorkerProbe Sources/{Dictation,Engine,Sample}.swift
else
  (cd Engine && "$UV" sync --locked --no-dev --python 3.12)
fi
Engine/.venv/bin/python -B Tests/test_engine.py
