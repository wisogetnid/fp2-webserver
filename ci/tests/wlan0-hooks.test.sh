#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/wlan0-hooks.sh's pre-up guard. The
# image ships no Wi-Fi config (tasks/spec-wifi-post-flash.md), so on a fresh
# flash pre-up must skip wpa_supplicant cleanly rather than start it against
# a missing file - and must still start it once fp2-wifi has written one.
# Fakes for wpa_supplicant and busybox `timeout` (macOS has neither), and a
# scratch file instead of /dev/tty1, let this run anywhere.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh

hooks="$(cd ../.. && pwd)/aports/fp2-server/wlan0-hooks.sh"
# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/wlan0-hooks.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin"
cat >"$work/bin/wpa_supplicant" <<EOF
#!/bin/sh
echo "\$*" >>"$work/wpa_calls"
EOF
# busybox-style: timeout [-s SIG] SECS PROG ARGS - drop the options, run PROG.
cat >"$work/bin/timeout" <<'EOF'
#!/bin/sh
[ "$1" = "-s" ] && shift 2
shift
exec "$@"
EOF
chmod +x "$work/bin/wpa_supplicant" "$work/bin/timeout"

conf="$work/wpa_supplicant.conf"
run_preup() {
	rm -f "$work/wpa_calls"
	PATH="$work/bin:$PATH" FP2_WIFI_CONF="$conf" FP2_WPA_SUPPLICANT="$work/bin/wpa_supplicant" \
		FP2_NETDIAG_OUT="$work/tty" FP2_WPA_PIDFILE="$work/pid" sh "$hooks" pre-up
}
wpa_calls() { wc -l <"$work/wpa_calls" 2>/dev/null | tr -d ' ' || echo 0; }

echo "=== no config file: skipped, exit 0 ==="
rm -f "$conf"
assert_status 0 "pre-up exits 0" run_preup
assert_eq "$(wpa_calls)" "0" "wpa_supplicant not started"
assert_eq "$(grep -c 'no Wi-Fi configured' "$work/tty")" "1" "skip is logged to the console"

echo "=== config without a network block: skipped ==="
printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=0\n' >"$conf"
assert_status 0 "pre-up exits 0" run_preup
assert_eq "$(wpa_calls)" "0" "wpa_supplicant not started"

echo "=== config as fp2-wifi writes it: started once, against that file ==="
printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=0\n\nnetwork={\n\tssid=49454545\n\tpsk=%s\n\tscan_ssid=1\n}\n' \
	f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e >"$conf"
assert_status 0 "pre-up exits 0" run_preup
assert_eq "$(wpa_calls)" "1" "wpa_supplicant started exactly once"
assert_eq "$(grep -c -- "-c$conf" "$work/wpa_calls")" "1" "started with -c pointing at the config"

assert_report
