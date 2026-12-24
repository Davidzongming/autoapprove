#!/bin/bash
# Shows what the current rules say about the cards AutoApprove has saved because it did not know their
# wording. Run it after changing the rules. It reads the file, prints to this window and sends nothing.
set -euo pipefail
FILE="${1:-$HOME/Library/Application Support/AutoApprove/unknown-cards.jsonl}"
if [[ "$FILE" != /* ]]; then FILE="$PWD/$FILE"; fi
cd "$(dirname "$0")"
if [[ ! -f "$FILE" ]]; then echo "No saved cards yet: $FILE"; exit 0; fi
mkdir -p .build/replay
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path .build/replay \
    Sources/Rules.swift Sources/ScanHealth.swift Sources/Strength.swift Sources/OwnRules.swift Sources/StrengthRules.swift Sources/MuseCards.swift \
    Sources/RuntimeLog.swift Sources/UnknownCards.swift Sources/WaitingCards.swift Checks/ReplayCards.swift -o .build/replay/replay-cards
.build/replay/replay-cards "$FILE"
