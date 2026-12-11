# Phase 0: the spike

Throwaway code that answers the questions HealthyPaws' design depends on, before the app is written. All figures are
from one Apple silicon Mac on macOS 27.2, with the databases of 10 December 2026 (daily 28207, main 63, bytecode 339).

## Run it

```bash
Tools/build-engines.sh          # OpenSSL, libcurl, PCRE2, json-c, ClamAV and YARA-X from source, into build/engines
Spike/build.sh                  # the command-line prototypes, into build/spike/bin
```

Download the definitions:

```bash
mkdir -p build/spike/definitions
echo "DatabaseMirror database.clamav.net" > build/spike/freshclam.conf
build/engines/bin/freshclam --config-file="$PWD/build/spike/freshclam.conf" \
    --datadir="$PWD/build/spike/definitions" --cvdcertsdir="$PWD/build/engines/certs" --stdout
```

Then:

```bash
build/spike/bin/scanner build/spike/definitions build/engines/certs mac <files, or @list>
build/spike/bin/engine <rule files> -- <files, or @list>
build/spike/bin/watch 60                       # file events from the watched places, for 60 s
Spike/xpc/build.sh                             # the sandboxed services; needs a Developer ID
build/spike/xpc/Spike.app/Contents/MacOS/Host "$PWD/build/spike/test" <rule files>
```

The host expects `build/spike/test` to hold `eicar.com` (the standard antivirus test file), `eicar.zip`, `marker.txt`
(any text holding `HEALTHYPAWS-HARMLESS-TEST-MARKER`), `apps/chess.zip` (any zipped app) and `apps/sys-python3` (any
program). Apple's rules are `XProtect.yara` and `XPScripts.yr` in
`/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources`.

## Definitions: filter at load, no splitting

The databases are loaded as Cisco ships them, and ClamAV's signature-load filter keeps the chosen types
(`scanner/SignatureTypes.swift`). Nothing is rewritten, so the signatures on the databases are checked at every load.

| Types loaded | Signatures | Memory | Load |
|---|---|---|---|
| Mac (Standard) | 36,870 | 33 MB (about 320 MB while loading) | 1.8 s |
| Mac, documents, email, web | 242,249 | 87 MB | 1.9 s |
| Mac and Windows | 3,366,815 | 867 MB | 4.8 s |
| Everything | 3,628,211 | 949 MB (about 1.1 GB peak) | 4.8 s |

Per type: Windows 3,329,945; documents 187,250; Linux 38,601; web 15,868; Android 14,329; email 2,261; other 2,228;
media 850; iOS 9. They add up to the "everything" row. Potentially unwanted apps are not loaded.

Two things to keep:

- **Load the bytecode database whole.** ClamAV asks the filter about each bytecode file by its number, then about the
  program's trigger signature. If one is dropped and not the other, the whole load fails as "Malformed database".
- **Set `MallocLargeCache=0`.** Without it, macOS keeps about 650 MB of memory the loader has freed.

## Speed and false positives

5,195 programs from an in-use Mac (14.7 GB), one thread:

| Engine | Time | Memory | Flagged |
|---|---|---|---|
| ClamAV, Mac set | 157 s | 33 MB | 0 |
| ClamAV, everything | 489 s | 950 MB | 0 |
| Apple's rules (591) | 62 to 74 s | 48 MB | 0 |

## Apple's rules without a JIT

YARA-X's `pulley` interpreter compiles the 591 rules in 0.27 s and scanned the same programs in 61.8 s; the JIT build
took 63 s. So the engine needs no `allow-jit`. Both of macOS's copies of the rules (version 5377) compile. Each of Apple's two files needs its own YARA namespace, because both
define `OSACompiledJXA`.

## Sandboxed services

`xpc/` runs the three services as the app would, signed with a Developer ID and the hardened runtime:

| Service | Can it open a file it wasn't handed? | Network | Result |
|---|---|---|---|
| Scanner | no | no | loads from the app group, scans open files it's passed, unpacks zips: 33 MB |
| Engine | no | no | compiles rules passed as text: 52 MB |
| Updater | no | yes | libfreshclam updates into the app group |

All three exit within 8 s of the host disconnecting. The Updater uses libfreshclam, not the `freshclam` program.

## What the build needed

- **Our own libcurl.** The system's uses LibreSSL, which clashes with OpenSSL 3 ("NULL X509 store").
- **`-DDARWIN` for ClamAV.** `cert_util.c` copies the Keychain's certificates only under that name, which ClamAV's
  build never defines. *Changed in Phase 1: libcurl is built with `USE_APPLE_SECTRUST`, so macOS verifies the servers'
  certificates and follows the Mac's trust settings, and `-DDARWIN` is gone.*
- **`dns_sd` for the version lookup.** `res_query` fails in the sandbox.
- **No `MACOSX_DEPLOYMENT_TARGET`** in the environment; it breaks ClamAV's Rust build.

## Watching

One FSEvents stream, with file events, over the home folder, the system folders in the design and the per-user
temporary folder, which it does report. `watch/main.swift` sorts events by path and name, then looks at each changed
file once every 2 s.

| Run | Events | CPU (one core) | Memory |
|---|---|---|---|
| 60 s of light use | 495 (8 a second), none flagged as lost | 0.04% | 2 MB |
| 420 s, with a 2.8 GB app copied and a from-scratch Rust build (47 s, 2,650 files) | 27,257 (65 a second), 30 flagged as lost | 0.52% | 4 MB |

- **Watching is cheap; scanning what it finds is the cost.** The heavy run turned up about 1,100 changed files of a
  kind Standard checks, roughly 50 s of one core at the speeds above (an estimate: nothing was scanned). So build
  folders need skipping, and the rate needs a limit.
- **Some history is lost under load**, so rechecking just the affected folder is needed.
- It reads file contents only in temporary and developer folders, so that a run from a terminal raises no privacy
  prompt; elsewhere it only asks the file system about each file.

## Licences

Every library and Rust crate the build adds was checked.

- **Engine (GPL-3.0):** YARA-X's 195 crates are all permissive (MIT, Apache-2.0, BSD, Zlib, Unicode).
- **Scanner and Updater (GPL-2.0):** libcurl, PCRE2 and json-c are permissive; libclammspack is LGPL-2.1; OpenSSL
  (Apache-2.0) is covered by ClamAV's OpenSSL exception.
- **Inside ClamAV itself** are two Apache-2.0 pieces, the YARA-derived `yara_*` files and the `openssl` Rust crate.
  The FSF counts Apache-2.0 as incompatible with GPL-2.0. This is how ClamAV is released and distributed; removing
  them would mean forking it.

## Not done yet

- Notarisation: it needs the release credentials.
- The Privacy Check's reading of macOS's permission records: it needs Full Disk Access.
- Detection tests against real samples, which belong in an isolated virtual machine.
- Watching during an hour of browsing and during an Xcode build.
- Whole-disk scan times, which need the scan cache; and false positives on a clean install with the top 100 apps.
- Helper memory and the time from download to verdict: there's no Helper yet.

## Sent upstream (ClamAV)

- [#1973](https://github.com/Cisco-Talos/clamav/pull/1973): a signature-load filter that drops a bytecode program's
  trigger fails the whole load.
- [#1974](https://github.com/Cisco-Talos/clamav/pull/1974): `DARWIN` is never defined, so the Keychain's certificates
  are never used. Defining it, as this build does, trusts every certificate in the system keychains, whatever its trust
  settings say.
- [#1975](https://github.com/Cisco-Talos/clamav/pull/1975): `cl_scandesc_ex` returns `CL_VIRUS` for a strong match
  outside all-match mode, although its header says it never does. Check the verdict as well as the return value.
