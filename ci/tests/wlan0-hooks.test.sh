#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/wlan0-hooks.sh.
#
# pre-up guard: the image ships no Wi-Fi config (tasks/spec-wifi-post-flash.md),
# so on a fresh flash pre-up must skip wpa_supplicant cleanly rather than
# start it against a missing file - and must still start it once fp2-wifi has
# written one.
#
# Stopping wpa_supplicant (post-down, and before every pre-up start): real
# hardware (tasks/todo.md Task 6) showed a wpa_supplicant still running on an
# OLD config with its pidfile gone - a second instance that failed to start
# (control socket taken) deleted the pidfile on exit. The pidfile-only
# post-down then killed nothing, `ifdown` still returned 0, and every new
# config written by fp2-wifi was silently ignored. Stopping must therefore
# not depend on the pidfile, and pre-up must clear any leftover instance
# before starting a new one.
#
# Fakes for wpa_supplicant, wpa_cli, pgrep, pkill and busybox `timeout`
# (macOS has neither the first two nor busybox's timeout), and a scratch file
# instead of /dev/tty1, let this run anywhere. Every fake appends to one
# shared call log, so the ORDER of calls can be asserted.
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
for fake in wpa_supplicant wpa_cli pkill; do
	cat >"$work/bin/$fake" <<EOF
#!/bin/sh
echo "$fake \$*" >>"$work/calls"
EOF
done
# pgrep: "nothing running" - so the hook's wait-for-exit loop ends at once.
cat >"$work/bin/pgrep" <<'EOF'
#!/bin/sh
exit 1
EOF
# busybox-style: timeout [-s SIG] SECS PROG ARGS - drop the options, run PROG.
cat >"$work/bin/timeout" <<'EOF'
#!/bin/sh
[ "$1" = "-s" ] && shift 2
shift
exec "$@"
EOF
chmod +x "$work/bin/"*

conf="$work/wpa_supplicant.conf"
run_hook() {
	rm -f "$work/calls"
	PATH="$work/bin:$PATH" FP2_WIFI_CONF="$conf" \
		FP2_WPA_SUPPLICANT="$work/bin/wpa_supplicant" FP2_WPA_CLI="$work/bin/wpa_cli" \
		FP2_PGREP="$work/bin/pgrep" FP2_PKILL="$work/bin/pkill" \
		FP2_NETDIAG_OUT="$work/tty" FP2_WPA_PIDFILE="$work/pid" sh "$hooks" "$1"
}
calls() { cat "$work/calls" 2>/dev/null | sed "s|$work|W|g" || true; }
count() { calls | grep -c "^$1" || true; }

write_valid_conf() {
	printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=0\n\nnetwork={\n\tssid=49454545\n\tpsk=%s\n\tscan_ssid=1\n}\n' \
		f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e >"$conf"
}

echo "=== pre-up, no config file: skipped, exit 0 ==="
rm -f "$conf"
assert_status 0 "pre-up exits 0" run_hook pre-up
assert_eq "$(count wpa_supplicant)" "0" "wpa_supplicant not started"
assert_eq "$(grep -c 'no Wi-Fi configured' "$work/tty")" "1" "skip is logged to the console"
assert_eq "$(count 'wpa_cli -i wlan0 terminate')" "1" "a leftover instance is still stopped"

echo "=== pre-up, config without a network block: skipped ==="
printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=0\n' >"$conf"
assert_status 0 "pre-up exits 0" run_hook pre-up
assert_eq "$(count wpa_supplicant)" "0" "wpa_supplicant not started"

echo "=== pre-up, config as fp2-wifi writes it: old instance stopped, then one started ==="
write_valid_conf
assert_status 0 "pre-up exits 0" run_hook pre-up
assert_eq "$(count wpa_supplicant)" "1" "wpa_supplicant started exactly once"
assert_eq "$(calls | grep '^wpa_supplicant' | grep -c -- "-cW/wpa_supplicant.conf")" "1" "started with -c pointing at the config"
assert_eq "$(calls | cut -d' ' -f1 | tr '\n' ' ')" \
	"wpa_cli pkill wpa_supplicant " "old instance stopped (terminate, then fallback kill) BEFORE the new start"

echo "=== post-down, pidfile gone (the hardware failure): still stopped ==="
rm -f "$work/pid"
assert_status 0 "post-down exits 0" run_hook post-down
assert_eq "$(count 'wpa_cli -i wlan0 terminate')" "1" "asked to terminate via its control socket"
assert_eq "$(calls | grep '^pkill' | grep -c -- '-iwlan0')" "1" "fallback kill matches wlan0's wpa_supplicant by command line, not pidfile"

echo "=== post-down, stale pidfile: removed ==="
echo 999999 >"$work/pid"
run_hook post-down >/dev/null 2>&1
assert_eq "$([ -e "$work/pid" ] && echo exists || echo gone)" "gone" "pidfile removed"

assert_report
