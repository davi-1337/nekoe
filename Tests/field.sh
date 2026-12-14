#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/tests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -parse-as-library \
    -DFIELD_PROBE -warnings-as-errors Sources/{Insertion,Dictation,Engine,Sample,Hotkeys}.swift \
    Tests/FieldProbe.swift -o .build/tests/FieldProbe
exec .build/tests/FieldProbe
