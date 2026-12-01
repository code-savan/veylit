#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d /tmp/veylit-audio.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
cp tests/AudioIntegration.swift "$TEST_DIR/main.swift"
swiftc -swift-version 5 "$TEST_DIR/main.swift" src/Audio.swift -o "$TEST_DIR/AudioIntegration"
"$TEST_DIR/AudioIntegration"
