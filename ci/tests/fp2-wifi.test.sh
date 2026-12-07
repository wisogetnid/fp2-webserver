#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/fp2-wifi.sh - the on-device helper
# that replaces the Wi-Fi config from stdin (see
# tasks/spec-wifi-post-flash.md). FP2_WIFI_CONF points it at a scratch file
# and FP2_WIFI_IFRESTART at a fake, so this runs on macOS as a normal user
# with no wlan0 at all.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh

helper="$(cd ../.. && pwd)/aports/fp2-server/fp2-wifi.sh"
# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/fp2-wifi.XXXXXX")"
trap 'rm -rf "$work"' EXIT

conf="$work/etc/wpa_supplicant/wpa_supplicant.conf"

# Fake restart: records each call, exits with $FAKE_RESTART_RC.
cat >"$work/restart" <<EOF
#!/bin/sh
echo restarted >>"$work/restart_calls"
exit "\${FAKE_RESTART_RC:-0}"
EOF
chmod +x "$work/restart"

# The IEEE 802.11i reference vector (SSID "IEEE", passphrase "password").
SSID_HEX=49454545
PSK=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e

run_helper() {
	FP2_WIFI_CONF="$conf" FP2_WIFI_IFRESTART="$work/restart" sh "$helper"
}
restart_calls() { wc -l <"$work/restart_calls" 2>/dev/null | tr -d ' ' || echo 0; }
reset_calls() { rm -f "$work/restart_calls"; }
mode_of() { ls -l "$1" | cut -c1-10; }

expected_conf() {
	cat <<EOF
ctrl_interface=/var/run/wpa_supplicant
update_config=0

network={
	ssid=$1
	psk=$2
	scan_ssid=1
}
EOF
}

echo "=== valid input, no existing config: written, mode 600, restarted once ==="
reset_calls
out="$(printf 'ssid_hex=%s\npsk=%s\n' "$SSID_HEX" "$PSK" | run_helper 2>&1)" && rc=0 || rc=$?
assert_eq "$rc" "0" "exits 0"
assert_eq "$(cat "$conf")" "$(expected_conf "$SSID_HEX" "$PSK")" "config has exactly the expected content"
assert_eq "$(mode_of "$conf")" "-rw-------" "config is mode 600"
assert_eq "$(restart_calls)" "1" "wlan0 restarted exactly once"
assert_eq "$(printf '%s' "$out" | grep -c "$PSK" || true)" "0" "PSK never printed"
assert_eq "$(ls -A "$(dirname "$conf")")" "wpa_supplicant.conf" "no temp file left behind"

echo "=== valid input, existing config: replaced, still exactly one network ==="
reset_calls
other_psk=0000000000000000000000000000000000000000000000000000000000000000
printf 'ssid_hex=6f6c64\npsk=%s\n' "$other_psk" | run_helper >/dev/null 2>&1
assert_eq "$(grep -c 'network=' "$conf")" "1" "exactly one network= block"
assert_eq "$(cat "$conf")" "$(expected_conf 6f6c64 "$other_psk")" "old network fully replaced"
assert_eq "$(restart_calls)" "1" "wlan0 restarted once"

echo "=== keys in either order, upper-case hex accepted ==="
reset_calls
printf 'psk=%s\nssid_hex=%s\n' "$PSK" "4945" | run_helper >/dev/null 2>&1 && rc=0 || rc=$?
assert_eq "$rc" "0" "psk before ssid_hex works"
printf 'ssid_hex=%s\npsk=%s\n' "4A4B" "$PSK" | run_helper >/dev/null 2>&1 && rc=0 || rc=$?
assert_eq "$rc" "0" "upper-case hex works"

echo "=== invalid input: refused, existing config untouched, no restart ==="
# Baseline config to compare against after every rejected input.
printf 'ssid_hex=%s\npsk=%s\n' "$SSID_HEX" "$PSK" | run_helper >/dev/null 2>&1
cp "$conf" "$work/baseline"
long_ssid="$(printf '41%.0s' $(seq 1 33))" # 33 bytes: one over the 802.11 limit
reject() {
	local desc="$1" input="$2"
	reset_calls
	local out
	out="$(printf '%b' "$input" | run_helper 2>&1)" && rc=0 || rc=$?
	assert_eq "$([ "$rc" -ne 0 ] && echo refused || echo "accepted (rc=0)")" "refused" "$desc: non-zero exit"
	assert_eq "$(cmp -s "$conf" "$work/baseline" && echo same || echo changed)" "same" "$desc: config untouched"
	assert_eq "$(restart_calls)" "0" "$desc: no restart"
	assert_eq "$(printf '%s' "$out" | grep -c 'SECRETLINE' || true)" "0" "$desc: rejected input not echoed"
}
reject "empty input" ""
reject "missing psk" "ssid_hex=$SSID_HEX\n"
reject "missing ssid_hex" "psk=$PSK\n"
reject "non-hex ssid" "ssid_hex=4945zz\npsk=$PSK\n"
reject "odd-length ssid" "ssid_hex=494\npsk=$PSK\n"
reject "empty ssid" "ssid_hex=\npsk=$PSK\n"
reject "33-byte ssid" "ssid_hex=$long_ssid\npsk=$PSK\n"
reject "63-char psk" "ssid_hex=$SSID_HEX\npsk=${PSK%?}\n"
reject "65-char psk" "ssid_hex=$SSID_HEX\npsk=${PSK}0\n"
reject "non-hex psk" "ssid_hex=$SSID_HEX\npsk=${PSK%?}g\n"
reject "raw passphrase as psk" "ssid_hex=$SSID_HEX\npsk=password\n"
reject "duplicate key" "ssid_hex=$SSID_HEX\nssid_hex=$SSID_HEX\npsk=$PSK\n"
# e.g. a sudo password line that sudo didn't consume (no prompt needed).
reject "unknown line" "SECRETLINE\nssid_hex=$SSID_HEX\npsk=$PSK\n"
reject "unknown key" "SECRETLINE=1\nssid_hex=$SSID_HEX\npsk=$PSK\n"

echo "=== restart failure: config written, non-zero exit reported ==="
reset_calls
printf 'ssid_hex=6f6c64\npsk=%s\n' "$PSK" | FAKE_RESTART_RC=3 run_helper >/dev/null 2>&1 && rc=0 || rc=$?
assert_eq "$rc" "3" "restart's exit code is passed through"
assert_eq "$(grep -c 'ssid=6f6c64' "$conf")" "1" "config was still written"

assert_report
