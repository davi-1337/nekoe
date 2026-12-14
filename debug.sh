#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
source Scripts/tools.sh
OFFLINE=0
action="open"
for arg in "$@"; do
  case "$arg" in
    --offline) OFFLINE=1 ;;
    --build) action="build" ;;
    --probe) action="probe" ;;
    *) fail "Usage: ./debug.sh [--offline] [--build | --probe]" ;;
  esac
done
check_mac
setup_engine "$ROOT/Engine"
build_app debug "$(engine_version)"
bundle="$ROOT/.build/debug/Nekoe.app"
case "$action" in
  build) printf '%s\n' "$bundle" ;;
  probe) exec "$bundle/Contents/MacOS/Nekoe" --probe ;;
  open)
    printf 'Opening Nekoe from .build/debug. Press ⌘J to quit.\n'
    open "$bundle"
    ;;
esac
