#!/bin/bash
# Runs build.sh in a temporary folder with stand-ins for the Apple tools and
# checks that a build which fails or is interrupted never loses the published app.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/build-script-check.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tools" "$work/repo/signing" "$work/repo/Resources"
cp build.sh "$work/repo/"
touch "$work/repo/Resources/Info.plist" "$work/repo/Resources/AppIcon.icns"
cat > "$work/repo/signing/identity.sh" <<'S'
SIGNING_IDENTITY=x SIGNING_BUNDLE_ID=x LOGIN_KEYCHAIN=x SIGNING_REQUIREMENT=x
load_signing_identity() { [[ "$SCENARIO" != test* ]]; }
verify_app_signature() { [[ "$SCENARIO" != unsigned ]]; }
S
cat > "$work/tools/xcrun" <<'S'
#!/bin/bash
if [[ "$*" == *show-sdk-path* ]]; then echo /sdk; exit; fi
while [ $# -gt 0 ]; do case "$1" in -o|-output) echo new > "$2";; esac; shift; done
S
printf '#!/bin/bash\n' > "$work/tools/codesign"
printf '#!/bin/bash\necho new > "${@: -1}"\n' > "$work/tools/ditto"
cat > "$work/tools/mv" <<'S'
#!/bin/bash
target="${@: -1}"
# The new app cannot be put in place.
if [[ "$SCENARIO" == blocked && "$1" == */AutoApprove.app && "$target" == */dist/AutoApprove.app ]]; then exit 1; fi
/bin/mv "$@" || exit
# The build is stopped just after the old app was moved away.
if [[ "$SCENARIO" == stopped && "$target" == */Previous.app ]]; then kill -TERM "$PPID"; fi
S
chmod +x "$work/tools/"*

run() { # scenario, expected content of the published app
    rm -rf "$work/repo/dist"
    mkdir -p "$work/repo/dist/AutoApprove.app/Contents/MacOS"
    echo old > "$work/repo/dist/AutoApprove.app/Contents/MacOS/AutoApprove"
    local code=0 found
    { SCENARIO="$1" PATH="$work/tools:$PATH" bash "$work/repo/build.sh" > "$work/output" 2>&1; } 2> /dev/null || code=$?
    found="$(cat "$work/repo/dist/AutoApprove.app/Contents/MacOS/AutoApprove" 2> /dev/null || echo missing)"
    if [[ "$found" != "$2" ]] || { [[ "$2" == new ]] && [[ "$code" != 0 ]]; } || { [[ "$2" == old ]] && [[ "$code" == 0 ]]; }; then
        echo "FAIL: build.sh, $1: published app is '$found' (exit $code), expected '$2'" >&2
        cat "$work/output" >&2
        exit 1
    fi
    if compgen -G "$work/repo/.build/package.*" > /dev/null; then echo "FAIL: build.sh, $1: staging folder left behind" >&2; exit 1; fi
}
# A test build works without the personal signing identity and never touches the published app.
test_build() { # scenario, whether the test app must exist
    rm -rf "$work/repo/dist" "$work/repo/.build"
    mkdir -p "$work/repo/dist/AutoApprove.app/Contents/MacOS"
    echo old > "$work/repo/dist/AutoApprove.app/Contents/MacOS/AutoApprove"
    local code=0
    SCENARIO="$1" PATH="$work/tools:$PATH" bash "$work/repo/build.sh" $2 > "$work/output" 2>&1 || code=$?
    [[ "$(cat "$work/repo/dist/AutoApprove.app/Contents/MacOS/AutoApprove")" == old && ! -e "$work/repo/dist/AutoApprove.zip" ]] ||
        { echo "FAIL: build.sh $2 changed the published app" >&2; exit 1; }
    if [[ "$3" == built ]]; then
        [[ "$code" == 0 && -e "$work/repo/.build/test/AutoApprove.app" ]] || { echo "FAIL: build.sh $2 (exit $code)" >&2; cat "$work/output" >&2; exit 1; }
    else
        [[ "$code" != 0 && ! -e "$work/repo/.build/test/AutoApprove.app" ]] || { echo "FAIL: build.sh $2 should have failed" >&2; exit 1; }
    fi
}
test_build test --test built
test_build test "" none
test_build test --tset none
run normal new
run unsigned old
run blocked old
run stopped old
echo 'PASS: 7 build script outcomes keep or replace the published app correctly'
