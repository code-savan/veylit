#!/bin/zsh
# Build script for Veylit — Dynamic Island for Mac
set -e
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Veylit.app"

echo "==> Cleaning"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Building MediaRemote adapter helper"
ADAPTER="$ROOT/third_party/mediaremote-adapter"
if [ ! -f "$ADAPTER/CMakeLists.txt" ]; then
  git -C "$ROOT" submodule update --init --recursive
fi
STAGE_ADAPTER="$ROOT/assets/adapter"
mkdir -p "$STAGE_ADAPTER"
if [ ! -d "$ADAPTER/build/MediaRemoteAdapter.framework" ]; then
  ( cd "$ADAPTER" && mkdir -p build && cd build \
    && cmake .. -DCMAKE_BUILD_TYPE=Release > /dev/null \
    && cmake --build . > /dev/null )
fi
cp "$ADAPTER/bin/mediaremote-adapter.pl" "$STAGE_ADAPTER/"
cp -R "$ADAPTER/build/MediaRemoteAdapter.framework" "$STAGE_ADAPTER/"
cp "$ADAPTER/build/MediaRemoteAdapterTestClient" "$STAGE_ADAPTER/"

echo "==> Compiling Swift"
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -module-name Veylit \
    -target "$ARCH-apple-macosx14.0" \
    -o "$BUILD/Veylit-$ARCH" "$ROOT"/src/*.swift
  strip -STx "$BUILD/Veylit-$ARCH"   # debug names only; takes about 2 MB off the download
done
lipo -create "$BUILD/Veylit-arm64" "$BUILD/Veylit-x86_64" -output "$APP/Contents/MacOS/Veylit"

echo "==> Generating app icon"
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
# assets/AppIcon.png is the 1024px master (made from AppIcon-source.png by scripts/prepare_icon.swift).
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x 128:icon_128x128 256:icon_128x128@2x 256:icon_256x256 512:icon_256x256@2x 512:icon_512x512 1024:icon_512x512@2x; do
  sips -z ${spec%%:*} ${spec%%:*} "$ROOT/assets/AppIcon.png" --out "$ICONSET/${spec##*:}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Writing Info.plist"
cp "$ROOT/assets/Info.plist" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "==> Bundling MediaRemote adapter"
cp "$STAGE_ADAPTER/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp -R "$STAGE_ADAPTER/MediaRemoteAdapter.framework" "$APP/Contents/Resources/"
cp "$STAGE_ADAPTER/MediaRemoteAdapterTestClient" "$APP/Contents/Resources/"

cp "$ADAPTER/LICENSE" "$APP/Contents/Resources/MediaRemoteAdapter-LICENSE"
cp "$ROOT/third_party/skylight-reference/LICENSE" "$APP/Contents/Resources/SkyLightWindow-LICENSE"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"

echo "==> App Intents metadata"
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  # The processor reads the intents from the compiler's constant values, not from
  # the sources. This pass only type-checks, so the app's code stays as built above.
  META="$BUILD/appintents"
  mkdir -p "$META"
  echo '["AppIntent","AppShortcutsProvider","AppEntity","AppEnum","EntityQuery","DynamicOptionsProvider"]' > "$META/protocols.json"
  swiftc -typecheck -wmo -suppress-warnings -swift-version 5 -module-name Veylit \
    -target arm64-apple-macosx14.0 \
    -emit-const-values-path "$META/Veylit.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$META/protocols.json" \
    "$ROOT"/src/*.swift
  print -l "$ROOT"/src/*.swift > "$META/sources.txt"
  print -l "$META/Veylit.swiftconstvalues" > "$META/constvalues.txt"
  xcrun appintentsmetadataprocessor --module-name Veylit --platform-family macOS \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --deployment-target 14.0 --target-triple arm64-apple-macosx14.0 \
    --sdk-root "$(xcrun --show-sdk-path)" --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --binary-file "$APP/Contents/MacOS/Veylit" --output "$APP/Contents/Resources" \
    --source-file-list "$META/sources.txt" --swift-const-vals-list "$META/constvalues.txt"
  # It also succeeds when it finds nothing, so make sure the actions are there.
  test -s "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata"
else
  echo "Native App Intents discovery requires full Xcode. veylit:// Shortcuts actions remain available."
fi

echo "==> Code signing"
# Developer ID (notarisable) if VEYLIT_SIGN_IDENTITY is set; otherwise the free,
# self-made "Veylit Self-Signed" identity when it's in the keychain (a stable
# identity, so macOS keeps Veylit's permissions across updates); else ad hoc.
if [[ -n "${VEYLIT_SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --sign "$VEYLIT_SIGN_IDENTITY" --timestamp "$APP/Contents/Resources/MediaRemoteAdapter.framework"
  codesign --force --options runtime --sign "$VEYLIT_SIGN_IDENTITY" --timestamp "$APP/Contents/Resources/MediaRemoteAdapterTestClient"
  codesign --force --options runtime --entitlements "$ROOT/assets/Veylit.entitlements" --sign "$VEYLIT_SIGN_IDENTITY" --timestamp "$APP"
elif security find-identity -p codesigning 2>/dev/null | grep -q "Veylit Self-Signed"; then
  for target in "$APP/Contents/Resources/MediaRemoteAdapter.framework" "$APP/Contents/Resources/MediaRemoteAdapterTestClient" "$APP"; do
    codesign --force --sign "Veylit Self-Signed" --timestamp=none "$target"
  done
else
  codesign --force --sign - --timestamp=none "$APP"
fi
codesign -v --deep "$APP"

echo "==> Building DMG"
DIST="$ROOT/dist"
STAGE="$DIST/stage"
rm -rf "$DIST"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/Veylit.app"
ln -sfn /Applications "$STAGE/Applications"
cp "$ROOT/docs/GETTING-STARTED.md" "$STAGE/Getting Started.md"
hdiutil create -ov -volname "Veylit" \
  -srcfolder "$STAGE" \
  -format UDZO \
  "$ROOT/Veylit.dmg"
rm -rf "$STAGE"

if [[ -n "${VEYLIT_NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$ROOT/Veylit.dmg" --keychain-profile "$VEYLIT_NOTARY_PROFILE" --wait
  xcrun stapler staple "$ROOT/Veylit.dmg"
fi

if [[ -f "$HOME/.veylit/update-signing-key" ]]; then
  echo "==> Signing update (Ed25519)"
  swift "$ROOT/scripts/sign_update.swift" sign "$ROOT/Veylit.dmg" > "$ROOT/Veylit.dmg.sig"
fi

echo "==> Done"
ls -lh "$ROOT/Veylit.dmg"
