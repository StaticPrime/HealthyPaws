#!/bin/bash
# Says which of the sources HealthyPaws' engines are built from have a newer release than the one pinned in
# Tools/build-engines.sh. Prints one line for each, and nothing when everything is current.
#
#   Tools/check-releases.sh
#
# It needs the GitHub command-line tool (gh), signed in or with GH_TOKEN set.
set -euo pipefail

cd "$(dirname "$0")/.."
pinned() { sed -n "s/^$1=//p" Tools/build-engines.sh; }

# newest <repository> <pattern with one group for the version> [releases|tags]: the highest version among the releases
# that match. Pre-releases don't count.
newest() {
    local query='.[] | select(.prerelease != true and .draft != true) | .tag_name'
    [ "${3:-releases}" = tags ] && query='.[].name'
    gh api "repos/$1/${3:-releases}?per_page=100" --jq "$query" | sed -nE "s/^$2\$/\\1/p" | tr _ . | sort -V | tail -1
}

report() {   # report <name> <pinned> <newest> <page>
    [ -z "${CHECK_VERBOSE:-}" ] || echo "$1: built $2, newest ${3:-unknown}" >&2
    [ -n "$3" ] || { echo "$1: no release found, so check $4 by hand"; return; }
    [ "$2" = "$3" ] || [ "$(printf '%s\n%s\n' "$2" "$3" | sort -V | tail -1)" = "$2" ] || echo "$1: $3 is out (built: $2). $4"
}

report ClamAV "$(pinned CLAMAV_VERSION)" "$(newest Cisco-Talos/clamav 'clamav-([0-9.]+)')" \
    https://github.com/Cisco-Talos/clamav/releases
report YARA-X "$(pinned YARAX_VERSION)" "$(newest VirusTotal/yara-x 'v([0-9.]+)')" \
    https://github.com/VirusTotal/yara-x/releases
# The long-term support line HealthyPaws is built on.
series=$(pinned OPENSSL_VERSION | cut -d. -f1,2)
report OpenSSL "$(pinned OPENSSL_VERSION)" "$(newest openssl/openssl "openssl-(${series//./\\.}\.[0-9]+)")" \
    https://github.com/openssl/openssl/releases
report curl "$(pinned CURL_VERSION)" "$(newest curl/curl 'curl-([0-9_]+)')" https://github.com/curl/curl/releases
report PCRE2 "$(pinned PCRE2_VERSION)" "$(newest PCRE2Project/pcre2 'pcre2-([0-9.]+)')" \
    https://github.com/PCRE2Project/pcre2/releases
report json-c "$(pinned JSONC_VERSION)" "$(newest json-c/json-c 'json-c-([0-9.]+)-[0-9]+' tags)" \
    https://github.com/json-c/json-c/tags
