#!/usr/bin/env bash
# Regression test for the `wifi:set` mise task (scripts/wifi-set.sh). A fake `ssh`
# first on PATH records its argv and stdin, so this checks exactly what would
# reach the phone - no device needed:
#   - the PSK derivation is pinned to the IEEE 802.11i / hostapd reference
#     vector (SSID "IEEE", passphrase "password"), so a broken PBKDF2 call
#     fails here instead of producing a phone that silently can't join Wi-Fi;
#   - awkward SSIDs arrive as exact hex;
#   - the raw passphrase never leaves the Mac.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh
repo_root="$(cd ../.. && pwd)"

# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/wifi-set.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin"
cat >"$work/bin/ssh" <<EOF
#!/bin/sh
printf '%s\n' "\$@" >"$work/ssh_argv"
cat >"$work/ssh_stdin"
EOF
# Fake ssh-keygen: without it, the USB-target path would rewrite the real
# ~/.ssh/known_hosts. Records its arguments only.
cat >"$work/bin/ssh-keygen" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$work/keygen_calls"
EOF
chmod +x "$work/bin/ssh" "$work/bin/ssh-keygen"

# stdin (not a TTY here) answers the two prompts: passphrase, then sudo password.
run_set() {
	rm -f "$work/ssh_argv" "$work/ssh_stdin" "$work/keygen_calls"
	printf '%s\n%s\n' "$1" "$2" |
		(cd "$repo_root" && PATH="$work/bin:$PATH" mise run wifi:set -- "${@:3}")
}
keygen_calls() { cat "$work/keygen_calls" 2>/dev/null || echo "(not called)"; }
# The target is the second-to-last ssh argument (options before it, command last).
ssh_target() { tail -n2 "$work/ssh_argv" | head -n1; }
ssh_called() { [ -e "$work/ssh_argv" ] && echo called || echo none; }
hex_of() { printf '%s' "$1" | xxd -p | tr -d '\n'; }

echo "=== IEEE/password reference vector ==="
run_set password sudopw IEEE >/dev/null 2>&1
assert_eq "$(cat "$work/ssh_stdin")" \
	"$(printf 'sudopw\nssid_hex=49454545\npsk=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e')" \
	"ssh stdin is exactly: sudo password, ssid_hex=, psk= (reference vector)"
assert_eq "$(ssh_target)" "user@172.16.42.1" "default target is the USB address"
assert_eq "$(keygen_calls)" "-R 172.16.42.1" "USB target: stale host key removed first (it changes every flash)"
assert_eq "$(grep -cx 'StrictHostKeyChecking=accept-new' "$work/ssh_argv")" "1" "USB target: new host key accepted on first use"
assert_eq "$(tail -n1 "$work/ssh_argv")" 'sudo -S -p "" fp2-wifi' "remote command runs fp2-wifi via sudo -S"
assert_eq "$(grep -c password "$work/ssh_argv" "$work/ssh_stdin" | awk -F: '{s+=$2} END {print s}')" "0" \
	"raw passphrase appears in neither ssh argv nor stdin"

echo "=== awkward SSID arrives as exact hex ==="
weird='a"b\c d é'
run_set password sudopw "$weird" >/dev/null 2>&1
assert_eq "$(sed -n 's/^ssid_hex=//p' "$work/ssh_stdin")" "$(hex_of "$weird")" "quote, backslash, space, non-ASCII round-trip"

echo "=== explicit target ==="
run_set password sudopw IEEE user@fairphone-fp2.local >/dev/null 2>&1
assert_eq "$(ssh_target)" "user@fairphone-fp2.local" "target argument is used"
assert_eq "$(keygen_calls)" "(not called)" "non-USB target: known_hosts untouched"
assert_eq "$(grep -c 'StrictHostKeyChecking' "$work/ssh_argv" || true)" "0" "non-USB target: normal strict host key checking"

echo "=== bad input refused before ssh ==="
assert_status 1 "empty SSID refused" run_set password sudopw ""
assert_eq "$(ssh_called)" "none" "no ssh for an empty SSID"
assert_status 1 "33-byte SSID refused" run_set password sudopw "$(printf 'A%.0s' $(seq 1 33))"
assert_eq "$(ssh_called)" "none" "no ssh for a 33-byte SSID"
assert_status 1 "7-char passphrase refused (WPA minimum is 8)" run_set 1234567 sudopw IEEE
assert_eq "$(ssh_called)" "none" "no ssh for a short passphrase"
assert_status 1 "64-char passphrase refused (WPA maximum is 63)" run_set "$(printf 'p%.0s' $(seq 1 64))" sudopw IEEE
assert_eq "$(ssh_called)" "none" "no ssh for a long passphrase"
assert_status 1 "empty sudo password refused" run_set password "" IEEE
assert_eq "$(ssh_called)" "none" "no ssh for an empty sudo password"

assert_report
