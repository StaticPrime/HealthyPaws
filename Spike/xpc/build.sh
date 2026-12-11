#!/bin/bash
# Builds and runs the Phase 0 XPC spike: a host and three sandboxed services, signed with a Developer ID.
#   Spike/xpc/build.sh [rule files…]
# DEVELOPER_ID_APPLICATION names the signing identity; without it, the first Developer ID Application one is used.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/Spike/xpc"
E="$ROOT/build/engines"
APP="$ROOT/build/spike/xpc/Spike.app"
IDENTITY="${DEVELOPER_ID_APPLICATION:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
TEAM=PNQZ3UU9R9
GROUP="$TEAM.com.pugglesoft.HealthyPaws"
CLAMAV_LIBS=(-L"$E/lib" -lclamav_static -lclammspack_static -lclamav_rust -lssl -lcrypto -lpcre2-8 -ljson-c
             -lxml2 -lz -lbz2 -liconv -framework CoreFoundation -framework Security -framework SystemConfiguration)
SWIFT=(swiftc -O -target arm64-apple-macos14.0 -Xcc -I"$E/include")

rm -rf "$ROOT/build/spike/xpc"
mkdir -p "$APP/Contents/MacOS" "$ROOT/build/spike/xpc/gen"
GEN="$ROOT/build/spike/xpc/gen"
printf '#include <clamav.h>\n' > "$GEN/scanner.h"
printf '#include <clamav.h>\n#include <libfreshclam.h>\n' > "$GEN/updater.h"
printf '#include <yara_x.h>\n' > "$GEN/engine.h"

plist() {   # plist <file> <identifier> <executable> <type> [extra xml]
    cat > "$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>$3</string>
<key>CFBundleName</key><string>$3</string>
<key>CFBundlePackageType</key><string>$4</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
${5:-}
</dict></plist>
PLIST
}

entitlements() {   # entitlements <file> <key xml…>
    local file="$1"; shift
    { echo '<?xml version="1.0" encoding="UTF-8"?>'
      echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
      echo '<plist version="1.0"><dict>'; printf '%s\n' "$@"; echo '</dict></plist>'; } > "$file"
}

GROUP_ENTITLEMENT="<key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>"
SANDBOX='<key>com.apple.security.app-sandbox</key><true/>'

service() {   # service <name> <environment xml> <entitlement xml> <swiftc arguments…>
    local name="$1" environment="$2" rights="$3"; shift 3
    local id="com.pugglesoft.HealthyPaws.spike.$name"
    local bundle="$APP/Contents/XPCServices/$id.xpc"
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
    cp "$E/certs/clamav.crt" "$bundle/Contents/Resources/"
    plist "$bundle/Contents/Info.plist" "$id" "$name" 'XPC!' \
        "<key>XPCService</key><dict><key>ServiceType</key><string>Application</string>$environment</dict>"
    "${SWIFT[@]}" -parse-as-library "$HERE/Protocols.swift" "$HERE/Service.swift" "$HERE/${name}Main.swift" \
        -o "$bundle/Contents/MacOS/$name" "$@"
    entitlements "$GEN/$name.entitlements" "$SANDBOX" "$rights"
    codesign --force --options runtime --timestamp=none --entitlements "$GEN/$name.entitlements" --sign "$IDENTITY" "$bundle"
}

service Scanner '<key>EnvironmentVariables</key><dict><key>MallocLargeCache</key><string>0</string></dict>' \
    "$GROUP_ENTITLEMENT" -import-objc-header "$GEN/scanner.h" "$ROOT/Spike/scanner/SignatureTypes.swift" "${CLAMAV_LIBS[@]}"
service Updater '' "$GROUP_ENTITLEMENT<key>com.apple.security.network.client</key><true/>" \
    -import-objc-header "$GEN/updater.h" -lfreshclam_static -lclamav_common "${CLAMAV_LIBS[@]}" -lcurl -lresolv
service Engine '' '' -import-objc-header "$GEN/engine.h" -L"$E/lib" -lyara_x_capi -liconv \
    -framework CoreFoundation -framework Security -framework SystemConfiguration

plist "$APP/Contents/Info.plist" com.pugglesoft.HealthyPaws.spike Host APPL
"${SWIFT[@]}" "$HERE/Protocols.swift" "$HERE/main.swift" -o "$APP/Contents/MacOS/Host"
entitlements "$GEN/Host.entitlements" "$GROUP_ENTITLEMENT"
codesign --force --options runtime --timestamp=none --entitlements "$GEN/Host.entitlements" --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP" && echo "built and signed"
