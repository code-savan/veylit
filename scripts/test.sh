#!/bin/zsh
# Compiles the real models and views with each test entry point and runs it.
#   tests/ActivitiesTests.swift  island models
#   tests/FocusTests.swift      tasks in Focus: order, time spent, undo, saving
#   tests/StatsTests.swift       what the anonymous count sends
#   tests/LightTests.swift       the living light: timing, drawing, clean up
#   tests/LockLightTests.swift  the charging light over the lock screen
#   tests/RecentTests.swift     clipboard, undo, tips, meeting glance
#   tests/ClipSourceTests.swift where copies came from, and how that is written out
#   tests/NotesTests.swift      floating notes: nothing is lost on the way to Apple Notes
#   tests/SpacesTests.swift     which desktops the grid shows, and the keys that reach them
#   tests/ShelfTests.swift      dropping temporary files and pictures, and screens above the island
#   tests/SecondPlayerTests.swift  music and a browser at once: which row shows, and what may be sent
#   tests/PlayersTests.swift    the list of everything playing: who has a row, and which buttons it gets
#   tests/PlayingTabTests.swift  opening what's playing: which browser tab is the right one, and slow answers
#   tests/TabsTests.swift       the order of the tabs: when Now Playing comes first, and that nothing moves while open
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
SOURCES=($(ls src/*.swift | grep -v '/main.swift$'))
for t in ActivitiesTests FocusTests DropTests StatsTests LightTests LockLightTests RecentTests NotesTests QuickShareTests SpacesTests ShelfTests SecondPlayerTests PlayersTests PlayingTabTests SiteIconTests StillPlayingTests TabsTests GlassTests UpdaterTests PetTests ClipSourceTests; do
  mkdir -p "$TEST_DIR/$t"
  cp "tests/$t.swift" "$TEST_DIR/$t/main.swift"
  echo "==> $t"
  swiftc -O -swift-version 5 -module-name Veylit -target "$(uname -m)-apple-macosx14.0" \
    $SOURCES "$TEST_DIR/$t/main.swift" -o "$TEST_DIR/$t/run" 2>&1 | grep -E "error" || true
  "$TEST_DIR/$t/run"
done
