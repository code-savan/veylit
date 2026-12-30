#!/bin/zsh
# Compiles the real models and views once, then links each test entry point to them and runs it.
#   tests/ActivitiesTests.swift  island models
#   tests/StatsTests.swift       what the anonymous count sends
#   tests/LightTests.swift       the living light: timing, drawing, clean up
#   tests/LockLightTests.swift  the charging light over the lock screen
#   tests/RecentTests.swift     clipboard, undo, tips, meeting glance
#   tests/ClipSourceTests.swift where copies came from, and how that is written out
#   tests/NotesTests.swift      floating notes: nothing is lost on the way to Apple Notes
#   tests/SpacesTests.swift     which desktops the grid shows, and the keys that reach them
#   tests/ShelfTests.swift      dropping temporary files and pictures, and screens above the island
#   tests/SecondPlayerTests.swift  music and a browser at once: which row shows, and what may be sent
#   tests/GlassTests.swift      the island keeps its Liquid Glass when a tab is clicked
#   tests/UpdaterTests.swift    updates: when they install, and that a failed one changes nothing
#   tests/PetTests.swift        the notch pets: each its own way across, never stuck, asleep when you're away
#   tests/DropTests.swift        Veylit Drop: wire formats, crypto (checked
#                                against OpenSSL), end-to-end transfers to a
#                                simulated Windows receiver, link server, OBEX
#   tests/QuickShareTests.swift  Drop to Android: messages checked against Google's
#                                protobuf definitions, transfers to a simulated phone
set -eu
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d /tmp/veylit-tests.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
TARGET="$(uname -m)-apple-macosx14.0"

# Runs swiftc, showing what it said only if it fails.
compile() {
  if ! swiftc -O -swift-version 5 -target "$TARGET" "$@" > "$TEST_DIR/log" 2>&1; then
    grep -A 3 "error:" "$TEST_DIR/log" || cat "$TEST_DIR/log"
    exit 1
  fi
}
# -wmo makes one object file, so the linker can't leave part of the app out.
compile_app() {
  echo "==> Compiling the app"
  compile -wmo -enable-testing -parse-as-library -module-name Veylit -emit-module -emit-module-path "$TEST_DIR/Veylit.swiftmodule" \
    -emit-library -static -o "$TEST_DIR/libVeylit.a" $SOURCES
}
SOURCES=($(ls src/*.swift | grep -v '/main.swift$'))
for t in ActivitiesTests DropTests StatsTests LightTests LockLightTests RecentTests NotesTests QuickShareTests SpacesTests ShelfTests SecondPlayerTests GlassTests UpdaterTests PetTests ClipSourceTests; do
  mkdir -p "$TEST_DIR/$t"
  [ -f "$TEST_DIR/libVeylit.a" ] || compile_app   # only before the first suite
  # The tests see everything in the app that isn't private. Errors still point at the real file and line.
  { echo "@testable import Veylit"; echo "#sourceLocation(file: \"tests/$t.swift\", line: 1)"; cat "tests/$t.swift"; } > "$TEST_DIR/$t/main.swift"
  echo "==> $t"
  compile -module-name "$t" -I "$TEST_DIR" "$TEST_DIR/$t/main.swift" "$TEST_DIR/libVeylit.a" -o "$TEST_DIR/$t/run"
  "$TEST_DIR/$t/run"
done
