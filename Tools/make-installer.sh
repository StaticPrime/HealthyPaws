#!/bin/bash
# Builds build/HealthyPaws.pkg, an installer that puts HealthyPaws.app in /Applications for all users, and beside it
# build/HealthyPaws.dSYM.zip (debug symbols, for reading crash reports from that build) and build/ReleaseSources (the
# source archives of what the engines are built from, which a release carries).
#
#   Tools/make-installer.sh
#
# The engines are built first if they aren't there yet (Tools/build-engines.sh).
#
# By default the app is ad-hoc signed and the installer is unsigned. That builds, but HealthyPaws' programs only talk to
# each other when they're signed by their developer's team, so such a copy can't scan. To sign for distribution, set
# these first (the release workflow does this on GitHub):
#
#   DEVELOPER_ID_APPLICATION      the identity that signs the app, "Developer ID Application: Name (TEAMID)"
#   DEVELOPER_ID_INSTALLER        the identity that signs the installer, "Developer ID Installer: Name (TEAMID)"
#
# To also notarize the signed installer with Apple and staple the ticket to it, set either
#
#   NOTARY_PROFILE                a profile saved with `xcrun notarytool store-credentials`, or
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                                 an App Store Connect API key: the .p8 file, its key ID and its issuer ID
set -euo pipefail

cd "$(dirname "$0")/.."
WORK="$PWD/build/Installer"
OUTPUT="$PWD/build/HealthyPaws.pkg"
SYMBOLS="$PWD/build/HealthyPaws.dSYM.zip"
# Not build/Sources: the Mac's disk ignores case, so that is build/sources, the folder the engines are built in.
SOURCES="$PWD/build/ReleaseSources"
SCRIPTS="$PWD/Installer/scripts"
fail() { echo "make-installer: $*" >&2; exit 1; }

NOTARIZE=false
if [ -n "${NOTARY_PROFILE:-}" ] || [ -n "${NOTARY_KEY_PATH:-}" ]; then
    NOTARIZE=true
    [ -n "${DEVELOPER_ID_APPLICATION:-}" ] && [ -n "${DEVELOPER_ID_INSTALLER:-}" ] \
        || fail "notarizing needs both DEVELOPER_ID_APPLICATION and DEVELOPER_ID_INSTALLER"
    if [ -z "${NOTARY_PROFILE:-}" ]; then
        [ -f "$NOTARY_KEY_PATH" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ] \
            || fail "an API key needs NOTARY_KEY_PATH (an existing .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER_ID"
    fi
fi

rm -rf "$WORK" "$OUTPUT" "$SYMBOLS" "$SOURCES"
mkdir -p "$WORK/root" "$WORK/packages" "$SOURCES"

# 1. The engines, and a Release archive of the app, for Macs with Apple silicon. The build log is only shown if it fails.
Tools/build-engines.sh
echo "Building HealthyPaws.app…"
if ! xcodebuild -project HealthyPaws.xcodeproj -scheme HealthyPaws -configuration Release \
        -derivedDataPath "$WORK/DerivedData" -archivePath "$WORK/HealthyPaws.xcarchive" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=NO archive > "$WORK/build.log" 2>&1; then
    grep -E "error:|\*\* ARCHIVE FAILED" "$WORK/build.log" || tail -40 "$WORK/build.log"
    echo "The build failed. The full log is in $WORK/build.log" >&2
    exit 1
fi
APP="$WORK/HealthyPaws.xcarchive/Products/Applications/HealthyPaws.app"
codesign --verify --strict --deep "$APP"

# What must be inside, and what each part may do.
HELPER="$APP/Contents/Library/LoginItems/HealthyPaws Helper.app"
AGENT="$APP/Contents/Library/LaunchAgents/com.pugglesoft.HealthyPaws.Helper.plist"
ENGINE="$HELPER/Contents/XPCServices/Engine.xpc"
SCANNER="$HELPER/Contents/XPCServices/Scanner.xpc"
UPDATER="$HELPER/Contents/XPCServices/Updater.xpc"
INSTALLER_SERVICE="$APP/Contents/XPCServices/UpdateInstaller.xpc"
TOOL="$APP/Contents/Helpers/healthypaws"
for part in "$HELPER" "$ENGINE" "$SCANNER" "$UPDATER" "$INSTALLER_SERVICE"; do
    [ -d "$part" ] || fail "the app has no $(basename "$part") ($part)"
done
PROGRAM=$(/usr/libexec/PlistBuddy -c "Print :BundleProgram" "$AGENT" 2>/dev/null) || fail "the Helper's launch agent names no program"
[ -x "$APP/$PROGRAM" ] || fail "the Helper's launch agent starts $PROGRAM, which isn't in the app"
/usr/libexec/PlistBuddy -c "Print :MachServices:com.pugglesoft.HealthyPaws.Link" "$AGENT" > /dev/null 2>&1 \
    || fail "the Helper's launch agent doesn't offer HealthyPaws Link, so no other app could ask it anything"
# The Helper lets the healthypaws command in by the identifier in its signature, which comes from the Info.plist built
# into it.
[ -x "$TOOL" ] || fail "the app has no healthypaws command ($TOOL)"
[ "$(codesign -dv "$TOOL" 2>&1 | sed -n 's/^Identifier=//p')" = com.pugglesoft.HealthyPaws.cli ] \
    || fail "the healthypaws command isn't signed as com.pugglesoft.HealthyPaws.cli, so the Helper wouldn't let it in"
[ -f "$SCANNER/Contents/Resources/clamav.crt" ] && [ -f "$UPDATER/Contents/Resources/clamav.crt" ] \
    || fail "the Scanner or the Updater lacks Cisco's certificate, so no definitions would load"
[ -f "$APP/Contents/Resources/licenses/HealthyPaws-GPL-3.0.txt" ] && [ -f "$APP/Contents/Resources/licenses/clamav/COPYING.txt" ] \
    || fail "the app lacks the licenses (Tools/build-engines.sh licenses)"

entitled() { codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -q "<key>$2</key>"; }
for part in "$ENGINE" "$SCANNER" "$UPDATER"; do
    entitled "$part" com.apple.security.app-sandbox || fail "$(basename "$part") isn't sandboxed"
done
for part in "$ENGINE" "$SCANNER"; do
    ! entitled "$part" com.apple.security.network.client || fail "$(basename "$part") may use the network, and mustn't"
done
! entitled "$ENGINE" com.apple.security.application-groups || fail "the Engine may read the shared folder, and mustn't"
entitled "$UPDATER" com.apple.security.network.client || fail "the Updater can't use the network"
! entitled "$HELPER" com.apple.security.app-sandbox || fail "the Helper is sandboxed, so it couldn't scan the Mac"
! entitled "$INSTALLER_SERVICE" com.apple.security.app-sandbox || fail "the update installer is sandboxed, so it couldn't install updates"
[ "$(/usr/libexec/PlistBuddy -c "Print :XPCService:JoinExistingSession" "$INSTALLER_SERVICE/Contents/Info.plist" 2>/dev/null)" = "true" ] \
    || fail "the update installer doesn't join the app's session, so macOS couldn't ask for the password"
# What only debug builds have: the self-test, and a rule that matches a harmless marker.
if grep -aqE "HPSelfTest|HEALTHYPAWS-HARMLESS-TEST-MARKER" "$HELPER/Contents/MacOS/HealthyPaws Helper"; then
    fail "the Helper was built with its debug code"
fi
[ -x "$SCRIPTS/postinstall" ] && sh -n "$SCRIPTS/postinstall" || fail "the installer's postinstall script is missing or doesn't parse"

DSYMS="$WORK/HealthyPaws.xcarchive/dSYMs"
[ -d "$DSYMS/HealthyPaws.app.dSYM" ] && [ -d "$DSYMS/HealthyPaws Helper.app.dSYM" ] || fail "the archive lacks debug symbols"
ditto -c -k --norsrc --noqtn --keepParent "$DSYMS" "$SYMBOLS"
for archive in openssl/openssl-*.tar.gz curl/curl-*.tar.xz pcre2/pcre2-*.tar.bz2 jsonc/json-c-*.tar.gz \
               clamav/clamav-*.tar.gz yarax/yara-x-*.tar.gz; do
    cp build/sources/$archive "$SOURCES/"
done

info() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }
IDENTIFIER=$(info CFBundleIdentifier)
VERSION=$(info CFBundleShortVersionString)
MIN_OS=$(info LSMinimumSystemVersion)
HOST_ARCHS=$(lipo -archs "$APP/Contents/MacOS/HealthyPaws" | tr ' ' ',')

# 2. With a Developer ID, sign everything again for distribution: the hardened runtime, a secure timestamp, and the
#    entitlements the build gave each part, without the one that lets a debugger attach. Nested code is signed first, so
#    each signature seals the ones inside it.
sign() {
    local bundle=$1 entitlements="$WORK/$(basename "$1").entitlements"
    codesign -d --entitlements - --xml "$bundle" > "$entitlements" 2>/dev/null || true
    if [ -s "$entitlements" ]; then
        /usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$entitlements" > /dev/null 2>&1 || true
    fi
    if [ -s "$entitlements" ] && [ "$(plutil -convert json -o - "$entitlements" 2>/dev/null || echo "{}")" != "{}" ]; then
        codesign --force --options runtime --timestamp --entitlements "$entitlements" --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
    else
        codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
    fi
}
if [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then
    # The build put its team in the app group and the code-signing requirements (HEALTHYPAWS_TEAM_ID): it must be the
    # team that signs.
    TEAM=$(sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p' <<< "$DEVELOPER_ID_APPLICATION")
    BUILT_FOR=$(/usr/libexec/PlistBuddy -c "Print :PawsTeamID" "$APP/Contents/Info.plist" 2>/dev/null)
    [ -z "$TEAM" ] || [ "$TEAM" = "$BUILT_FOR" ] \
        || fail "the app was built for team $BUILT_FOR: set HEALTHYPAWS_TEAM_ID to $TEAM (Config/Release.xcconfig)"
    echo "Signing HealthyPaws with the Developer ID…"
    for part in "$ENGINE" "$SCANNER" "$UPDATER" "$HELPER" "$INSTALLER_SERVICE" "$TOOL" "$APP"; do sign "$part"; done
    codesign --verify --strict --deep "$APP"
fi

# 3. The app package. Installers normally update any other copy of an app they find on the disk (in a build folder, say)
#    instead of installing it where they should, so relocation is turned off.
echo "Packaging…"
ditto "$APP" "$WORK/root/HealthyPaws.app"
pkgbuild --quiet --analyze --root "$WORK/root" "$WORK/components.plist"
index=0
while plutil -extract "$index" xml1 -o /dev/null "$WORK/components.plist" 2>/dev/null; do
    plutil -replace "$index.BundleIsRelocatable" -bool NO "$WORK/components.plist"
    index=$((index + 1))
done
pkgbuild --quiet --root "$WORK/root" --component-plist "$WORK/components.plist" --install-location /Applications \
    --scripts "$SCRIPTS" --identifier "$IDENTIFIER" --version "$VERSION" "$WORK/packages/HealthyPawsApp.pkg"

# 4. The installer: the startup disk only, macOS $MIN_OS or later, and Macs with Apple silicon only. Signed when there's
#    a Developer ID.
cat > "$WORK/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>HealthyPaws</title>
    <options customize="never" require-scripts="false" hostArchitectures="$HOST_ARCHS"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions>
            <os-version min="$MIN_OS"/>
        </allowed-os-versions>
    </volume-check>
    <choices-outline>
        <line choice="default">
            <line choice="$IDENTIFIER"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="$IDENTIFIER" visible="false">
        <pkg-ref id="$IDENTIFIER"/>
    </choice>
    <pkg-ref id="$IDENTIFIER" version="$VERSION" onConclusion="none">#HealthyPawsApp.pkg</pkg-ref>
</installer-gui-script>
XML
if [ -n "${DEVELOPER_ID_INSTALLER:-}" ]; then
    echo "Signing the installer with the Developer ID…"
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" \
        --sign "$DEVELOPER_ID_INSTALLER" --timestamp "$OUTPUT"
    pkgutil --check-signature "$OUTPUT" > /dev/null
else
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" "$OUTPUT"
fi

# 5. Notarization: Apple checks the installer and the app inside it, then the ticket is stapled to the installer so
#    Gatekeeper accepts it even offline.
notary() {
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool "$@" --keychain-profile "$NOTARY_PROFILE"
    else
        xcrun notarytool "$@" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
    fi
}
if $NOTARIZE; then
    echo "Notarizing with Apple (usually a few minutes)…"
    notary submit "$OUTPUT" --wait --timeout 1h --output-format json > "$WORK/notary.json" || true
    STATUS=$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || echo "no answer")
    if [ "$STATUS" != Accepted ]; then
        SUBMISSION=$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null || true)
        [ -n "$SUBMISSION" ] && notary log "$SUBMISSION" "$WORK/notary-log.json" > /dev/null 2>&1 && cat "$WORK/notary-log.json"
        fail "notarization failed ($STATUS). Apple's answer is in $WORK/notary.json"
    fi
    xcrun stapler staple -q "$OUTPUT"
    xcrun stapler validate -q "$OUTPUT"
    spctl --assess --type install "$OUTPUT" 2>/dev/null || fail "Gatekeeper doesn't accept the notarized installer"
fi

if $NOTARIZE; then STATE="signed with the Developer ID and notarized"
elif [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then STATE="signed with the Developer ID, not notarized"
else STATE="ad-hoc signed, not notarized: it can't scan"
fi
echo "Built $OUTPUT (HealthyPaws $VERSION, $IDENTIFIER, $HOST_ARCHS, $STATE)"
echo "Its debug symbols: $SYMBOLS"
echo "The engines' sources: $SOURCES"
