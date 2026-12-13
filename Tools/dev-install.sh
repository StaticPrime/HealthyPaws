#!/bin/bash
# Builds a debug copy of HealthyPaws, puts it in /Applications and opens it, then shows HealthyPaws' log messages until
# Control-C.
#
#   Tools/dev-install.sh            build, install, open, and show the logs
#   Tools/dev-install.sh --no-logs  the same, without the logs
#
# Debug builds must be signed by a team (see Config/Debug.xcconfig). The engines have to be built first, with
# Tools/build-engines.sh. Opening the app registers HealthyPaws Helper as a login item; to take that back, run
# /Applications/HealthyPaws.app/Contents/MacOS/HealthyPaws -HPUnregister YES
set -euo pipefail

cd "$(dirname "$0")/.."
fail() { echo "dev-install: $*" >&2; exit 1; }
LOGS=true
for arg in "$@"; do
    case "$arg" in
        --no-logs) LOGS=false ;;
        *) fail "unknown argument \"$arg\". Use --no-logs, or nothing." ;;
    esac
done
grep -qs "^ *DEVELOPMENT_TEAM *= *[A-Z0-9]" Config/Signing.xcconfig \
    || fail "debug builds must be signed by a team: put DEVELOPMENT_TEAM in Config/Signing.xcconfig (see Config/Debug.xcconfig)"
[ -f build/engines/licenses/HealthyPaws-GPL-3.0.txt ] || fail "build the engines first: Tools/build-engines.sh"

mkdir -p build
echo "Building HealthyPaws…"
if ! xcodebuild -project HealthyPaws.xcodeproj -scheme HealthyPaws -configuration Debug -derivedDataPath "$PWD/build/DerivedData" \
        -allowProvisioningUpdates build > build/dev-install.log 2>&1; then
    grep -E "error:" build/dev-install.log | sort -u || tail -40 build/dev-install.log
    fail "the build failed. The full log is in build/dev-install.log"
fi

# The copy that's open, and its Helper, make way for the new one.
pkill -x HealthyPaws 2>/dev/null || true
echo "Copying it into /Applications…"
rm -rf /Applications/HealthyPaws.app
ditto build/DerivedData/Build/Products/Debug/HealthyPaws.app /Applications/HealthyPaws.app
# A copy run from Xcode registers the Helper in its own build folder, and macOS keeps opening that one; a copy from
# HealthyPaws' installer leaves a registration launchd checks against its signature, which this build's Helper doesn't
# match. Take the registration back, so opening this copy registers its own.
/Applications/HealthyPaws.app/Contents/MacOS/HealthyPaws -HPUnregister YES > /dev/null 2>&1 || true
pkill -f "LoginItems/HealthyPaws Helper.app/Contents/MacOS/HealthyPaws Helper" 2>/dev/null || true
open /Applications/HealthyPaws.app
if $LOGS; then
    echo "HealthyPaws' log messages follow (Control-C stops them; HealthyPaws keeps running)."
    exec /usr/bin/log stream --level info --style compact --predicate 'subsystem BEGINSWITH "com.pugglesoft.HealthyPaws"'
fi
