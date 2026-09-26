#!/usr/bin/env bash
# Regression test for the `wifi:psk` mise task (mise.toml) - pins it against
# the standard IEEE 802.11i / hostapd test vector (SSID "IEEE", passphrase
# "password"), the same one used by hand while building the task, so a
# future edit that breaks the PBKDF2 call (wrong hash, wrong iteration
# count, wrong key length, swapped argument order) fails loudly here instead
# of producing a device that silently can't join Wi-Fi.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh
repo_root="$(cd ../.. && pwd)"

got="$(cd "$repo_root" && mise run wifi:psk -- password IEEE 2>/dev/null)"
assert_eq "$got" "$(printf 'ssid=IEEE\npsk=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e')" \
	"wifi:psk prints both fields, matching the IEEE/password reference vector"

got_ssid="$(printf '%s\n' "$got" | sed -n 's/^ssid=//p')"
got_psk="$(printf '%s\n' "$got" | sed -n 's/^psk=//p')"
assert_eq "$got_ssid" "IEEE" "printed ssid= echoes the input SSID unchanged"
assert_eq "${#got_psk}" "64" "printed psk= is 64 hex characters (256-bit key, not SHA1's default 160-bit)"

assert_report
