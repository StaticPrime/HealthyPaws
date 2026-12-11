#!/bin/bash
# Builds the two engines HealthyPaws scans with, and the libraries they need:
#
#   OpenSSL, PCRE2, json-c and libcurl  ->  libclamav and libfreshclam (ClamAV)
#   YARA-X's C library
#
# Everything is built from the upstream sources, unchanged, for Apple silicon and macOS 14, as static libraries.
# Each source is pinned by its SHA-256 (YARA-X by its commit), so the same script always builds the same code.
#
# macOS has a libcurl, but it uses a different TLS library from the OpenSSL ClamAV hands it certificates through, so
# libfreshclam would fail (or worse) with it. HealthyPaws builds its own, for HTTPS only, on the same OpenSSL.
#
# Usage: Tools/build-engines.sh [step ...]     steps: openssl curl pcre2 jsonc clamav yarax licenses (default: all)
# Output: build/engines/{include,lib,bin,licenses}, with downloaded sources in build/sources.
#
# Needs Xcode's command line tools and rustup. CMake is used if installed; otherwise it's fetched into build/tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCES="$ROOT/build/sources"
TOOLS="$ROOT/build/tools"
PREFIX="$ROOT/build/engines"
STAGE="$ROOT/build/stage"
# The path compiled into the libraries: empty and writable by nobody, so nothing can ever be loaded from it, and no
# folder of the Mac that built them ends up in the app. The files are installed into a staging folder instead.
BAKED=/var/empty/healthypaws
JOBS="$(sysctl -n hw.ncpu)"

MIN_MACOS=14.0
# The C compilers are given the minimum macOS directly. The variable is left unset because with it, Rust fails to load
# its own compile-time plugins ("can't find crate"). Rust's code then asks for macOS 11 or later, which is fine.
unset MACOSX_DEPLOYMENT_TARGET
export RUSTUP_TOOLCHAIN=1.95.0   # YARA-X 1.25 needs 1.95
# Source paths in error messages, without this Mac's folders. (ClamAV's build sets RUSTFLAGS, so this is the variable
# Cargo reads first.)
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=~"$'\x1f'"--remap-path-prefix=$ROOT=."
C_PATHS="-ffile-prefix-map=$ROOT=."

OPENSSL_VERSION=3.5.10
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
PCRE2_VERSION=10.49
PCRE2_SHA256=53c156e1ba416a20da8e65395daa132da0d80e76910424caca3fcdae7831d384
JSONC_VERSION=0.19
JSONC_SHA256=37ad0249902e301bd9052bf712e511fcc6acff4ecaad4b5900aad9ce564e26de
JSONC_TAG=json-c-0.19-20260627
CURL_VERSION=8.24.0
CURL_SHA256=fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174
CLAMAV_VERSION=1.5.5
CLAMAV_SHA256=90284644e5568732c15fc4f4312fd0f09ac14c14e5b29fba3909d4da4e281b1e
YARAX_VERSION=1.25.0
YARAX_COMMIT=ae2d36586f36726d268d634437ec23c701d941f2

say() { printf '\n==> %s\n' "$*"; }

# fetch <name> <url> <sha256>: downloads a source archive into build/sources/<name> and unpacks it there.
fetch() {
    local name="$1" url="$2" sha="$3" dir="$SOURCES/$1"
    local file="$dir/${url##*/}"
    mkdir -p "$dir"
    [ -f "$file" ] || curl -fL --retry 3 -sS -o "$file" "$url"
    echo "$sha  $file" | shasum -a 256 -c - >/dev/null || { echo "Checksum mismatch: $file" >&2; exit 1; }
    rm -rf "$dir/src" && mkdir "$dir/src"
    tar -xf "$file" -C "$dir/src" --strip-components 1
}

# collect: copies what was just installed into the staging folder to build/engines.
collect() { mkdir -p "$PREFIX" && cp -R "$STAGE$BAKED/." "$PREFIX/" && rm -rf "$STAGE"; }

built() { [ -f "$PREFIX/.built-$1" ] && [ "$(cat "$PREFIX/.built-$1")" = "$2" ]; }
mark() { mkdir -p "$PREFIX" && echo "$2" > "$PREFIX/.built-$1"; }

find_cmake() {
    if command -v cmake >/dev/null; then CMAKE=cmake; return; fi
    CMAKE="$TOOLS/venv/bin/cmake"
    [ -x "$CMAKE" ] && return
    say "Fetching CMake into build/tools"
    python3 -m venv "$TOOLS/venv"
    "$TOOLS/venv/bin/pip" install --quiet --disable-pip-version-check "cmake>=3.28,<5"
}

find_rust() {
    command -v rustup >/dev/null || { echo "rustup is needed (https://rustup.rs)" >&2; exit 1; }
    rustup toolchain list | grep -q "^$RUSTUP_TOOLCHAIN-" || rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
}

build_openssl() {
    built openssl "$OPENSSL_VERSION" && return
    say "OpenSSL $OPENSSL_VERSION"
    fetch openssl "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" "$OPENSSL_SHA256"
    (cd "$SOURCES/openssl/src"
     # No engines or loadable modules, and a configuration folder nobody can write to, so nothing outside the app
     # can add code to the scanner through OpenSSL.
     ./Configure darwin64-arm64-cc no-shared no-module no-engine no-legacy no-tests no-apps no-docs \
         -mmacosx-version-min="$MIN_MACOS" --prefix="$BAKED" --libdir=lib --openssldir="$BAKED/ssl" >configure.log
     make -j"$JOBS" build_libs >build.log 2>&1
     make install_dev DESTDIR="$STAGE" >install.log 2>&1)
    collect
    mark openssl "$OPENSSL_VERSION"
}

cmake_build() {   # cmake_build <source dir> [options]
    local src="$1"; shift
    rm -rf "$src/../cmake-build"
    # Configured from inside the build folder: ClamAV's probe of the Rust compiler leaves a library where it's run.
    (cd "$src/.." && "$CMAKE" -S "$src" -B "$src/../cmake-build" -Wno-dev \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$BAKED" -DCMAKE_C_FLAGS="$C_PATHS" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
        "$@") >"$src/../configure.log"
    "$CMAKE" --build "$src/../cmake-build" -j "$JOBS" >"$src/../build.log" 2>&1
    DESTDIR="$STAGE" "$CMAKE" --install "$src/../cmake-build" >"$src/../install.log"
    collect
}

build_curl() {
    built curl "$CURL_VERSION" && return
    say "curl $CURL_VERSION"
    fetch curl "https://github.com/curl/curl/releases/download/curl-${CURL_VERSION//./_}/curl-$CURL_VERSION.tar.xz" "$CURL_SHA256"
    # HTTPS only: no other protocol, no .netrc, nothing kept between runs. Servers' certificates are verified by macOS
    # (SecTrust), which follows the Mac's trust settings, so no certificate file is read.
    cmake_build "$SOURCES/curl/src" -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_CURL_EXE=OFF \
        -DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF \
        -DCURL_USE_OPENSSL=ON -DUSE_APPLE_SECTRUST=ON -DOPENSSL_ROOT_DIR="$PREFIX" -DOPENSSL_USE_STATIC_LIBS=ON \
        -DCURL_DISABLE_DICT=ON -DCURL_DISABLE_FILE=ON -DCURL_DISABLE_FTP=ON -DCURL_DISABLE_GOPHER=ON \
        -DCURL_DISABLE_IMAP=ON -DCURL_DISABLE_IPFS=ON -DCURL_DISABLE_MQTT=ON -DCURL_DISABLE_POP3=ON \
        -DCURL_DISABLE_RTSP=ON -DCURL_DISABLE_SMB=ON -DCURL_DISABLE_SMTP=ON -DCURL_DISABLE_TELNET=ON \
        -DCURL_DISABLE_TFTP=ON -DCURL_DISABLE_WEBSOCKETS=ON -DCURL_DISABLE_NETRC=ON -DCURL_DISABLE_ALTSVC=ON \
        -DCURL_DISABLE_HSTS=ON -DCURL_DISABLE_COOKIES=ON -DCURL_DISABLE_DOH=ON \
        -DCURL_DISABLE_LDAP=ON -DCURL_DISABLE_LDAPS=ON -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DCURL_USE_LIBSSH2=OFF -DUSE_NGHTTP2=OFF -DCURL_BROTLI=OFF \
        -DCURL_ZSTD=OFF -DCURL_ZLIB=ON -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=none -DCURL_CA_FALLBACK=OFF
    mark curl "$CURL_VERSION"
}

build_pcre2() {
    built pcre2 "$PCRE2_VERSION" && return
    say "PCRE2 $PCRE2_VERSION"
    fetch pcre2 "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$PCRE2_VERSION/pcre2-$PCRE2_VERSION.tar.bz2" "$PCRE2_SHA256"
    # No JIT: the scanner is sandboxed without it.
    cmake_build "$SOURCES/pcre2/src" -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DPCRE2_SUPPORT_JIT=OFF \
        -DPCRE2_BUILD_PCRE2GREP=OFF -DPCRE2_BUILD_TESTS=OFF
    mark pcre2 "$PCRE2_VERSION"
}

build_jsonc() {
    built jsonc "$JSONC_VERSION" && return
    say "json-c $JSONC_VERSION"
    fetch jsonc "https://github.com/json-c/json-c/releases/download/$JSONC_TAG/json-c-$JSONC_VERSION.tar.gz" "$JSONC_SHA256"
    cmake_build "$SOURCES/jsonc/src" -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_APPS=OFF \
        -DBUILD_TESTING=OFF -DDISABLE_WERROR=ON
    mark jsonc "$JSONC_VERSION"
}

build_clamav() {
    built clamav "$CLAMAV_VERSION" && return
    say "ClamAV $CLAMAV_VERSION"
    fetch clamav "https://github.com/Cisco-Talos/clamav/releases/download/clamav-$CLAMAV_VERSION/clamav-$CLAMAV_VERSION.tar.gz" "$CLAMAV_SHA256"
    # UnRAR stays off: its license doesn't allow it in GPL programs. The bytecode runs in ClamAV's interpreter.
    # Without UnRAR, ClamAV's static build leaves its header off the include path of the command-line tools.
    local flags="-I$SOURCES/clamav/src/libclamunrar_iface -DCURL_STATICLIB $C_PATHS"
    cmake_build "$SOURCES/clamav/src" \
        -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" -DCMAKE_OBJC_FLAGS="$flags" \
        -DENABLE_STATIC_LIB=ON -DENABLE_SHARED_LIB=OFF -DENABLE_JSON_SHARED=OFF \
        -DENABLE_UNRAR=OFF -DENABLE_MILTER=OFF -DENABLE_TESTS=OFF -DENABLE_EXAMPLES=OFF \
        -DENABLE_MAN_PAGES=OFF -DENABLE_DOXYGEN=OFF -DENABLE_APP=ON -DBYTECODE_RUNTIME=interpreter \
        -DOPENSSL_ROOT_DIR="$PREFIX" -DOPENSSL_USE_STATIC_LIBS=ON \
        -DPCRE2_INCLUDE_DIR="$PREFIX/include" -DPCRE2_LIBRARY="$PREFIX/lib/libpcre2-8.a" \
        -DJSONC_INCLUDE_DIR="$PREFIX/include/json-c" -DJSONC_LIBRARY="$PREFIX/lib/libjson-c.a" \
        -DCURL_DIR="$PREFIX/lib/cmake/CURL" \
        -DAPP_CONFIG_DIRECTORY="$BAKED/etc" -DDATABASE_DIRECTORY="$BAKED/db" -DCVD_CERTS_DIRECTORY="$BAKED/certs"
    # libfreshclam needs ClamAV's common code too, which ClamAV doesn't install.
    cp "$SOURCES/clamav/cmake-build/common/libcommon.a" "$PREFIX/lib/libclamav_common.a"
    mark clamav "$CLAMAV_VERSION"
}

# Besides its core, YARA-X's modules: those that read Mac, Windows, Linux and .NET programs, hashes and arithmetic.
YARAX_FEATURES="capi,pulley,yara-x/constant-folding,yara-x/exact-atoms,yara-x/fast-regexp"
YARAX_MODULES="hash-module,macho-module,pe-module,elf-module,dotnet-module,math-module,string-module,time-module,console-module"

build_yarax() {
    built yarax "$YARAX_VERSION $YARAX_MODULES" && return
    say "YARA-X $YARAX_VERSION"
    local dir="$SOURCES/yarax"
    if [ ! -d "$dir/src/.git" ]; then
        mkdir -p "$dir"
        git clone --quiet --depth 1 --branch "v$YARAX_VERSION" https://github.com/VirusTotal/yara-x.git "$dir/src"
    fi
    [ "$(git -C "$dir/src" rev-parse HEAD)" = "$YARAX_COMMIT" ] || { echo "YARA-X is not the pinned commit" >&2; exit 1; }
    # The interpreter (pulley) instead of compiling rules to machine code, so the engine needs no JIT permission.
    (cd "$dir/src"
     cargo build --release --locked -p yara-x-capi --no-default-features \
         --features "$YARAX_FEATURES" --features "$YARAX_MODULES" \
         >"$dir/build.log" 2>&1)
    mkdir -p "$PREFIX/lib" "$PREFIX/include"
    cp "$dir/src/target/release/libyara_x_capi.a" "$PREFIX/lib/"
    cp "$dir/src/capi/include/yara_x.h" "$PREFIX/include/"
    mark yarax "$YARAX_VERSION $YARAX_MODULES"
}

# notices <name> <folder>: copies the license files at the top of a source folder into build/engines/licenses/<name>.
notices() {
    mkdir -p "$PREFIX/licenses/$1"
    find "$2" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) \
        -exec cp {} "$PREFIX/licenses/$1/" \;
}

# crate_notices <name> <source folder> <Cargo.toml> [cargo options]: the licenses of every Rust crate built into an
# engine, with a list of them.
crate_notices() {
    local name="$1" src="$2" manifest="$3"; shift 3
    (cd "$src" && cargo metadata --format-version 1 --locked --filter-platform aarch64-apple-darwin \
        --manifest-path "$manifest" "$@") | python3 -I -c '
import json, pathlib, shutil, sys
data, out = json.load(sys.stdin), pathlib.Path(sys.argv[1])
packages = {p["id"]: p for p in data["packages"]}
nodes = {n["id"]: n for n in data["resolve"]["nodes"]}
# Only what is linked in: normal dependencies, not those that merely help build or test.
wanted, queue = set(), [data["resolve"]["root"]]
while queue:
    node = queue.pop()
    if node in wanted:
        continue
    wanted.add(node)
    queue += [d["pkg"] for d in nodes[node]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
out.mkdir(parents=True, exist_ok=True)
lines = []
for package in sorted((packages[i] for i in wanted), key=lambda p: (p["name"], p["version"])):
    label = package["name"] + "-" + package["version"]
    lines.append("%s %s: %s %s" % (package["name"], package["version"], package["license"] or "see its folder",
                                   package["repository"] or ""))
    folder = pathlib.Path(package["manifest_path"]).parent
    for file in folder.iterdir():
        if file.is_file() and file.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")):
            (out / label).mkdir(exist_ok=True)
            shutil.copyfile(file, out / label / file.name)
(out / "CRATES.txt").write_text("\n".join(lines) + "\n")
' "$PREFIX/licenses/$name-crates"
}

# The licenses that go into the app, and YARA-X's source, which a release carries beside the others'.
build_licenses() {
    say "Licenses"
    rm -rf "$PREFIX/licenses" && mkdir -p "$PREFIX/licenses"
    cp "$ROOT/LICENSE" "$PREFIX/licenses/HealthyPaws-GPL-3.0.txt"
    cp "$ROOT/LICENSES/GPL-2.0.txt" "$PREFIX/licenses/HealthyPaws-GPL-2.0.txt"
    cp "$ROOT/LICENSING.md" "$PREFIX/licenses/HealthyPaws-LICENSING.md"
    local name
    for name in openssl curl pcre2 jsonc clamav yarax; do notices "$name" "$SOURCES/$name/src"; done
    # ClamAV also carries code of others, each with its license.
    cp "$SOURCES"/clamav/src/COPYING/* "$PREFIX/licenses/clamav/"
    crate_notices clamav "$SOURCES/clamav/src" "$SOURCES/clamav/src/libclamav_rust/Cargo.toml" --offline
    crate_notices yarax "$SOURCES/yarax/src" "$SOURCES/yarax/src/capi/Cargo.toml" --no-default-features \
        --features "$YARAX_FEATURES" --features "$YARAX_MODULES"
    git -C "$SOURCES/yarax/src" archive --format=tar.gz --prefix="yara-x-$YARAX_VERSION/" \
        -o "$SOURCES/yarax/yara-x-$YARAX_VERSION.tar.gz" HEAD
}

steps=("${@:-}")
[ -n "${steps[0]}" ] || steps=(openssl curl pcre2 jsonc clamav yarax licenses)
find_cmake
find_rust
for step in "${steps[@]}"; do "build_$step"; done
say "Engines are in $PREFIX"
ls "$PREFIX/lib"
