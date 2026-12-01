#!/bin/zsh
# Compiles the real models and views with a test entry point and runs it.
set -eu
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d /tmp/veylit-tests.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
cp tests/ActivitiesTests.swift "$TEST_DIR/main.swift"
swiftc -swift-version 5 -module-name Veylit -target arm64-apple-macosx14.0 \
  $(ls src/*.swift | grep -v '/main.swift$') "$TEST_DIR/main.swift" -o "$TEST_DIR/VeylitTests"
"$TEST_DIR/VeylitTests"
