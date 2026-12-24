#!/bin/bash
# The replay tool on a small sample: every kind of verdict, a damaged line, a missing file, and the
# saved file itself stays as it is. $1 is the built tool.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/replay-check.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: replay: $1" >&2; cat "$work/output" >&2; exit 1; }
cp Checks/replay-sample.jsonl "$work/cards.jsonl"
"$1" "$work/cards.jsonl" > "$work/output"
for line in 'waits (relaxed: ordinary Allow)  ·  Gmail: Allow Yo to search Gmail?' '      ? Call Anna' 'red line  ·  Gmail: Allow Yo to search Gmail?' 'Always allow  ·  Slack: 允许Yo搜索最后一封邮件？' \
            '3 cards, 1 lines that cannot be read' '  1  red line' '  1  waits' '  1  Always allow' '  2 of them are no longer unknown to the rules'; do
    grep -Fxq -- "$line" "$work/output" || fail "missing: $line"
done
cmp -s Checks/replay-sample.jsonl "$work/cards.jsonl" || fail 'the file was changed'
if "$1" "$work/none.jsonl" > "$work/output"; then fail 'a missing file is an error'; fi
# The script around it: nothing saved yet is no error.
HOME="$work" bash replay-cards.sh > "$work/output" || fail 'no saved cards yet'
grep -q 'No saved cards yet' "$work/output" || fail 'it should say that there are no cards'
echo 'PASS: 13 replay checks on a sample of saved cards'
