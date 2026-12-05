#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="$(tr -d '\n' < VERSION)"
"$ROOT/scripts/make-icon.sh"
APP="$ROOT/build/AetherNotchQuota.app"
swift build -c release --triple arm64-apple-macosx13.0
BIN_DIR="$(swift build -c release --triple arm64-apple-macosx13.0 --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/NotchQuota" "$APP/Contents/MacOS/NotchQuota"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-$VERSION}" "$APP/Contents/Info.plist"
cp -R "$BIN_DIR/NotchQuota_NotchQuota.bundle" "$APP/Contents/Resources/"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/"
SPARKLE="$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$ROOT/.build/artifacts/sparkle/Sparkle/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
if [ -n "${SIGNING_IDENTITY:-}" ]; then
  for COMPONENT in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$FRAMEWORK/Versions/B/$COMPONENT"
  done
  codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$FRAMEWORK"
fi
# Extract AppIntents metadata when toolchain & swiftconstvalues are available (Shortcuts & Spotlight discovery).
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  AI_CONSTS="$(find "$ROOT/.build" -path "*Release*/*NotchQuota*.build/Objects-normal/arm64/*.swiftconstvalues" 2>/dev/null || true)"
  if [ -n "$AI_CONSTS" ]; then
    AI_TMP="$(mktemp -d "${TMPDIR:-/tmp}/notchquota-ai.XXXXXX")"
    find "$ROOT/Sources/NotchQuota" -maxdepth 1 -name "*.swift" > "$AI_TMP/sources.txt"
    printf '%s\n' "$AI_CONSTS" > "$AI_TMP/consts.txt"
    SDK_ROOT="$(xcrun --show-sdk-path --sdk macosx)"
    TC_DIR="$(dirname "$(dirname "$(xcrun --find swiftc)")")"
    XCODE_VER="$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')"
    xcrun appintentsmetadataprocessor \
      --output "$APP/Contents/Resources" \
      --toolchain-dir "$TC_DIR" \
      --module-name NotchQuota \
      --sdk-root "$SDK_ROOT" \
      --xcode-version "${XCODE_VER:-16A0}" \
      --platform-family macOS \
      --deployment-target 13.0 \
      --target-triple arm64-apple-macosx13.0 \
      --source-file-list "$AI_TMP/sources.txt" \
      --swift-const-vals-list "$AI_TMP/consts.txt" >/dev/null 2>&1 || true
    rm -rf "$AI_TMP"
  fi
fi
# SwiftPM's generated resource accessor also checks beside the main bundle.
# The app ships the resource bundle inside its own Resources; ResourceLocator selects it explicitly.
if [ -n "${SIGNING_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
printf 'Built %s (%s)\n' "$APP" "$VERSION"
