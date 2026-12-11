#!/bin/zsh
# Compiles the real models and views with each test entry point and runs it.
#   tests/ActivitiesTests.swift  island models
#   tests/StatsTests.swift       what the anonymous count sends
#   tests/DropTests.swift        Veylit Drop: wire formats, crypto (checked
#                                against OpenSSL), end-to-end transfers to a
#                                simulated Windows receiver, link server, OBEX
set -eu
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d /tmp/veylit-tests.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SOURCES=($(ls src/*.swift | grep -v '/main.swift$'))
for t in ActivitiesTests DropTests StatsTests; do
  mkdir -p "$TEST_DIR/$t"
  cp "tests/$t.swift" "$TEST_DIR/$t/main.swift"
  echo "==> $t"
  swiftc -O -swift-version 5 -module-name Veylit -target "$(uname -m)-apple-macosx14.0" \
    $SOURCES "$TEST_DIR/$t/main.swift" -o "$TEST_DIR/$t/run" 2>&1 | grep -E "error" || true
  "$TEST_DIR/$t/run"
done
