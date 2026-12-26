#!/bin/bash
set -euo pipefail
# An image path is relative to the folder the script was started from.
IMAGE="${1:-}"
if [[ -n "$IMAGE" && "$IMAGE" != /* ]]; then IMAGE="$PWD/$IMAGE"; fi
cd "$(dirname "$0")"
MODULE_CACHE=".build/ModuleCache-$(printf '%s' "$PWD" | shasum -a 256 | cut -c1-12)"
mkdir -p "$MODULE_CACHE"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Checks/RulesChecks.swift -o .build/rules-check
.build/rules-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Checks/WorkflowChecks.swift -o .build/workflow-check
.build/workflow-check
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos15.2" \
    -module-cache-path "$MODULE_CACHE" Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/MuseMainAX.swift Sources/Detector.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Checks/CaptureChecks.swift \
    -o .build/capture-check
.build/capture-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Strength.swift Sources/OwnRules.swift Sources/SettingsChange.swift Checks/SettingsChangeChecks.swift -o .build/settings-change-check
.build/settings-change-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/RuntimeLog.swift Checks/CrossSpaceChecks.swift -o .build/cross-space-check
.build/cross-space-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/SettingsChange.swift Sources/RunState.swift Checks/RunStateChecks.swift -o .build/run-state-check
.build/run-state-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Checks/RecoveryChecks.swift -o .build/recovery-check
.build/recovery-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Checks/MuseCardsChecks.swift -o .build/muse-cards-check
.build/muse-cards-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Checks/StrengthChecks.swift -o .build/strength-check
.build/strength-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Checks/ScanLoopChecks.swift -o .build/scan-loop-check
.build/scan-loop-check
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Checks/ReplayCards.swift -o .build/replay-check
bash Checks/ReplayCheck.sh .build/replay-check
xcrun swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Checks/ScreenControlChecks.swift -o .build/screen-control-check
.build/screen-control-check
# Random cards. FUZZ_SEED and FUZZ_ROUNDS choose other ones and more of them.
xcrun swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$MODULE_CACHE" \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Sources/SettingsChange.swift Sources/RunState.swift Checks/FuzzChecks.swift -o .build/fuzz-check
.build/fuzz-check
# The app itself, exactly as build.sh compiles it: no check program includes App.swift.
APP_SOURCES="$(grep -oE 'Sources/[A-Za-z]+\.swift' build.sh)"
xcrun swiftc -swift-version 5 -parse-as-library -typecheck -D MUSE_MAIN_RELEASE -target "$(uname -m)-apple-macos15.2" \
    -module-cache-path "$MODULE_CACHE" $APP_SOURCES
echo 'PASS: the app sources type-check in the release configuration'
bash Checks/BuildScriptCheck.sh
# The passive capture path must stay read-only: no AX action or attribute write may appear in it.
if awk '/^enum MuseCaptureStore/,/^}/' Sources/MuseMainAX.swift | grep -nE 'PerformAction|SetAttributeValue|kAXPressAction|AXShowMenu|kAXCancelAction|CGEvent'; then
    echo 'FAIL: MuseCaptureStore must not perform any action' >&2
    exit 1
fi
[ "$(awk '/^enum MuseCaptureStore/,/^}/' Sources/MuseMainAX.swift | wc -l)" -gt 20 ]
echo 'PASS: 1 capture path is read-only (no AX action in MuseCaptureStore)'
# Scrolling must only ever ask for AXScrollToVisible: one action call, never a press, neither in
# the scroll function itself nor in the two that lead to it.
scroll="$(awk '/static func scrollIntoView/,/^    }$/' Sources/MuseMainAX.swift)"
callers="$(awk '/func scrollMuse/,/^    }$/' Sources/MuseMainAX.swift; awk '/private func scroll\(/,/^    }$/' Sources/App.swift; awk '/func finishScroll/,/^    }$/' Sources/App.swift)"
scroll_fail() { echo "FAIL: $1" >&2; exit 1; }
[ "$(printf '%s\n' "$callers" | grep -cE 'func (scrollMuse|scroll|finishScroll)\(')" -eq 3 ] || scroll_fail 'the scroll functions were renamed; update check.sh'
[ "$(printf '%s\n' "$scroll" | grep -oE 'PerformAction' | wc -l)" -eq 1 ] || scroll_fail 'scrollIntoView must contain exactly one action'
printf '%s\n' "$scroll" | grep -q 'AXUIElementPerformAction(button, MuseScrollPolicy.scrollAction as CFString)' || scroll_fail 'the one action must be the scroll'
if printf '%s\n' "$callers" | grep -n 'PerformAction' ||
   printf '%s\n%s\n' "$scroll" "$callers" | grep -nE 'kAXPressAction|"AX[A-Z]|authorizeInput|perform(Muse)? *\(|activate *\(|CGEvent|kAXRaiseAction|AXSetValue|SetAttributeValue'; then
    scroll_fail 'the scroll path must only scroll'
fi
# A press hidden in a new helper would add an action somewhere: Allow, Always allow and the scroll are all there are.
[ "$(grep -oE 'PerformAction' Sources/MuseMainAX.swift | wc -l)" -eq 3 ] || scroll_fail 'MuseMainAX.swift must contain exactly three actions'
# Detector.swift holds the older detector, which build.sh leaves out of the app.
if grep -nE 'PerformAction|CGEvent([^A-Za-z]|$)|CGEventPost|SetAttributeValue' $(ls Sources/*.swift | grep -vE '/(MuseMainAX|Detector)\.swift$'); then
    scroll_fail 'only MuseMainAX.swift may act on Muse'
fi
if grep -nE 'CGEvent([^A-Za-z]|$)|CGEventPost|SetAttributeValue' Sources/MuseMainAX.swift; then scroll_fail 'MuseMainAX.swift may only use AX actions'; fi
[ "$(grep -oE 'PerformAction' Sources/Detector.swift | wc -l)" -eq 2 ] || scroll_fail 'Detector.swift must contain exactly its two old actions'
[ "$(grep -oE 'kAXCancelAction as|kAXPressAction as|CGEvent\(' Sources/Detector.swift | sort | uniq -c | tr -s ' \n' ' ')" = "$(printf ' 4 CGEvent( 1 kAXCancelAction as 1 kAXPressAction as ')" ] ||
    scroll_fail 'Detector.swift must contain exactly its old events and actions'
echo 'PASS: 1 scroll path only scrolls (no press, focus or window action)'
plutil -lint Resources/Info.plist
if [ -d 'dist/AutoApprove.app' ]; then
    source ./signing/identity.sh
    load_signing_identity
    verify_app_signature 'dist/AutoApprove.app'
    xcrun lipo 'dist/AutoApprove.app/Contents/MacOS/AutoApprove' -verify_arch arm64 x86_64
    plutil -lint 'dist/AutoApprove.app/Contents/Info.plist'
    unzip -tq dist/AutoApprove.zip
    stage="$(mktemp -d "${TMPDIR:-/tmp}/muse-package-check.XXXXXX")"
    trap 'rm -rf "$stage"' EXIT
    ditto -x -k dist/AutoApprove.zip "$stage"
    verify_app_signature "$stage/AutoApprove.app"
    diff -qr 'dist/AutoApprove.app' "$stage/AutoApprove.app"
else
    echo 'SKIP: no dist/AutoApprove.app, so its signature and ZIP were not checked. Run bash build.sh first.'
fi
if [[ -n "$IMAGE" ]]; then
    xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos15.2" \
        -module-cache-path "$MODULE_CACHE" Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift Sources/MuseMainAX.swift Sources/Detector.swift Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Sources/ScanLoop.swift Checks/ImageCheck.swift \
        -o .build/image-check
    .build/image-check "$IMAGE"
fi
