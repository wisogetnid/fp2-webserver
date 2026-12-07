#!/bin/sh
# Set the FP2's Wi-Fi network (replacing any previous one) over SSH.
# Usage: scripts/wifi-set.sh <ssid> [target=user@172.16.42.1]
# Normally run as `mise run wifi:set <ssid> [target]`.
#
# The image carries no Wi-Fi config (tasks/spec-wifi-post-flash.md); this is
# the post-flash step that adds one, and it must be repeated after every
# flash:rootfs (that overwrites userdata). Default target is USB networking,
# the only way in before Wi-Fi exists; pass user@fairphone-fp2.local to
# switch networks later over the current Wi-Fi (the session drops when the
# network changes - expected).
#
# The PSK is derived HERE (PBKDF2-SHA1, 4096 rounds, SSID as salt - the same
# as wpa_passphrase), so the raw passphrase never leaves the Mac: it goes to
# python3 on stdin, never argv or env. The SSID is sent as hex, so no byte in
# it needs escaping anywhere. What reaches ssh's stdin is exactly: the sudo
# password (consumed by `sudo -S`), then `ssid_hex=` and `psk=` for
# aports/fp2-server/fp2-wifi.sh. Covered by ci/tests/wifi-set-task.test.sh,
# which pins the derivation to the IEEE 802.11i reference vector.
#
# Prompts don't echo on a TTY; with stdin not a TTY (the test) they're plain
# line reads.
set -eu
ssid="${1:-}"
target="${2:-user@172.16.42.1}"
[ -n "$ssid" ] || { echo "ERROR: empty SSID" >&2; exit 1; }

ask() {
	if [ -t 0 ]; then
		printf '%s: ' "$1" >&2
		trap 'stty echo' EXIT INT TERM
		stty -echo
		IFS= read -r answer || answer=""
		stty echo
		trap - EXIT INT TERM
		printf '\n' >&2
	else
		IFS= read -r answer || answer=""
	fi
}

ask "Wi-Fi passphrase for $ssid"
payload="$(printf '%s\n' "$answer" | python3 -c '
import hashlib, os, sys
ssid = os.fsencode(sys.argv[1])
pw = sys.stdin.readline().rstrip("\n")
if not 1 <= len(ssid) <= 32:
    sys.exit("ERROR: SSID must be 1..32 bytes, got %d" % len(ssid))
if not (8 <= len(pw) <= 63 and all(32 <= ord(c) <= 126 for c in pw)):
    sys.exit("ERROR: WPA passphrase must be 8..63 printable ASCII characters")
psk = hashlib.pbkdf2_hmac("sha1", pw.encode(), ssid, 4096, 32).hex()
print("ssid_hex=" + ssid.hex())
print("psk=" + psk)
' "$ssid")"
answer=""

ask "sudo password for $target"
sudo_pw="$answer"
answer=""
[ -n "$sudo_pw" ] || { echo "ERROR: empty sudo password" >&2; exit 1; }

# Host key: the image bakes no SSH host keys, so every flash generates new
# ones and the old known_hosts entry makes ssh refuse outright ("REMOTE HOST
# IDENTIFICATION HAS CHANGED"). For the USB address only, drop the stale
# entry and accept whatever key the phone presents on first use - trusting
# the cable (a direct point-to-point link) instead of a fingerprint check.
# Any other target keeps ssh's normal strict checking.
set --
case "${target#*@}" in
172.16.42.1)
	ssh-keygen -R 172.16.42.1 >/dev/null 2>&1 || true
	set -- -o StrictHostKeyChecking=accept-new
	;;
esac

echo "configuring Wi-Fi on $target ..." >&2
{ printf '%s\n' "$sudo_pw"; printf '%s\n' "$payload"; } | ssh "$@" "$target" 'sudo -S -p "" fp2-wifi'
