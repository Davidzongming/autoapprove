#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TASK_ROOT="$PWD"
BUILD_DIR="$TASK_ROOT/.build"
APP_DIR="$TASK_ROOT/dist/AutoApprove.app"
ZIP_PATH="$TASK_ROOT/dist/AutoApprove.zip"
source "$TASK_ROOT/signing/identity.sh"
load_signing_identity
# Clang's cached PCH files contain absolute paths; a moved project needs a new cache namespace.
MODULE_CACHE="$BUILD_DIR/ModuleCache-$(printf '%s' "$TASK_ROOT" | shasum -a 256 | cut -c1-12)"
mkdir -p "$MODULE_CACHE" "$TASK_ROOT/dist"
stage="$(mktemp -d "$BUILD_DIR/package.XXXXXX")"
# If the build stops between the two moves at the end, the published app goes back first.
cleanup() {
    if [[ -e "$stage/Previous.app" && ! -e "$APP_DIR" ]]; then mv "$stage/Previous.app" "$APP_DIR" || return; fi
    rm -rf "$stage"
}
trap cleanup EXIT
staged_app="$stage/AutoApprove.app"
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
# Both slices use only system frameworks; the installed app needs no Xcode or package manager.
for ARCH in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -parse-as-library -D MUSE_MAIN_RELEASE \
        -sdk "$SDK_PATH" -target "$ARCH-apple-macos15.2" \
        -module-cache-path "$MODULE_CACHE" \
        Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/StrengthRules.swift Sources/Detector.swift Sources/MuseCards.swift Sources/MuseMainAX.swift Sources/SettingsChange.swift Sources/RunState.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/App.swift \
        -o "$BUILD_DIR/AutoApprove-$ARCH"
done
xcrun lipo -create "$BUILD_DIR/AutoApprove-arm64" "$BUILD_DIR/AutoApprove-x86_64" \
    -output "$staged_app/Contents/MacOS/AutoApprove"
cp Resources/Info.plist "$staged_app/Contents/Info.plist"
cp Resources/AppIcon.icns "$staged_app/Contents/Resources/AppIcon.icns"
codesign --force --sign "$SIGNING_IDENTITY" --keychain "$LOGIN_KEYCHAIN" --identifier "$SIGNING_BUNDLE_ID" \
    --timestamp=none --requirements "=designated => $SIGNING_REQUIREMENT" "$staged_app"
verify_app_signature "$staged_app"
ditto -c -k --keepParent "$staged_app" "$stage/AutoApprove.zip"

# Leave the published app alone until its replacement has signed and verified successfully.
if [[ -e "$APP_DIR" ]]; then mv "$APP_DIR" "$stage/Previous.app"; fi
mv "$staged_app" "$APP_DIR"
mv -f "$stage/AutoApprove.zip" "$ZIP_PATH"
echo "Built: $APP_DIR"
