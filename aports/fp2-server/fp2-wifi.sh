#!/bin/sh
# fp2-wifi: replace the device's Wi-Fi network, then bring wlan0 up on it.
# Installed as /usr/bin/fp2-wifi and run as root, normally via
# `mise run wifi:set` from the Mac over USB-SSH - see
# tasks/spec-wifi-post-flash.md. The image itself carries no Wi-Fi config at
# all; this is the only thing that ever writes one.
#
# Input is two lines on STDIN, never argv (sudo logs argv, `ps` shows it):
#   ssid_hex=<SSID bytes as hex, 1..32 bytes>
#   psk=<64 hex chars: the derived WPA key, never the raw passphrase>
# Both are pure hex, so no SSID byte (quotes, backslashes, newlines) ever
# needs escaping - wpa_supplicant reads an unquoted ssid= as hex natively,
# and an unquoted psk= as the pre-derived key.
#
# One network at a time: the whole file is replaced, atomically (temp file in
# the same directory, then mv), so a power cut leaves the old or the new
# config, never half of one. Nothing is written unless all input is valid.
# Rejected input is never echoed back: a stray line can be a sudo password
# that sudo didn't consume.
#
# FP2_WIFI_CONF / FP2_WIFI_IFRESTART exist only so ci/tests/fp2-wifi.test.sh
# can run this on macOS - same pattern as content-sync.sh's
# CONTENT_SYNC_CONFD. The defaults are exactly the installed behaviour.
set -eu

conf="${FP2_WIFI_CONF:-/etc/wpa_supplicant/wpa_supplicant.conf}"
ifrestart="${FP2_WIFI_IFRESTART:-}"

die() {
	echo "fp2-wifi: ERROR: $*" >&2
	exit 1
}

is_hex() {
	case "$1" in
	'' | *[!0-9a-fA-F]*) return 1 ;;
	esac
}

ssid_hex=""
psk=""
seen_ssid=0
seen_psk=0
while IFS= read -r line || [ -n "$line" ]; do
	case "$line" in
	ssid_hex=*)
		[ "$seen_ssid" = 0 ] || die "ssid_hex given more than once"
		ssid_hex="${line#ssid_hex=}"
		seen_ssid=1
		;;
	psk=*)
		[ "$seen_psk" = 0 ] || die "psk given more than once"
		psk="${line#psk=}"
		seen_psk=1
		;;
	'') ;;
	*) die "unexpected input line (not shown) - expected only ssid_hex= and psk=" ;;
	esac
done

[ "$seen_ssid" = 1 ] || die "no ssid_hex= line on stdin"
[ "$seen_psk" = 1 ] || die "no psk= line on stdin"
is_hex "$ssid_hex" || die "ssid_hex is empty or not hex"
[ $((${#ssid_hex} % 2)) -eq 0 ] || die "ssid_hex has an odd number of hex digits"
[ "${#ssid_hex}" -le 64 ] || die "SSID is longer than 32 bytes"
{ is_hex "$psk" && [ "${#psk}" -eq 64 ]; } ||
	die "psk must be the 64-hex-char derived key, not a passphrase"

dir="$(dirname "$conf")"
mkdir -p "$dir"
umask 077
tmp="$(mktemp "$dir/.wpa_supplicant.conf.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
cat >"$tmp" <<EOF
ctrl_interface=/var/run/wpa_supplicant
update_config=0

network={
	ssid=$ssid_hex
	psk=$psk
	scan_ssid=1
}
EOF
chmod 600 "$tmp"
mv -f "$tmp" "$conf"
trap - EXIT
echo "fp2-wifi: Wi-Fi config replaced ($((${#ssid_hex} / 2))-byte SSID)"

if [ -n "$ifrestart" ]; then
	"$ifrestart"
	exit $?
fi

# ifdown first: ifupdown-ng treats `ifup` on an interface it already
# considers up as a no-op, and post-down stops the old wpa_supplicant.
ifdown wlan0 >/dev/null 2>&1 || true
ifup wlan0 || {
	echo "fp2-wifi: ERROR: ifup wlan0 failed - config is written, see above" >&2
	exit 3
}

# Verify the value, not ifup's exit code: an address is what matters.
i=0
while [ "$i" -lt 20 ]; do
	addr="$(ip -4 -o addr show dev wlan0 2>/dev/null | awk '{ print $4; exit }')"
	if [ -n "$addr" ]; then
		echo "fp2-wifi: wlan0 is up: $addr"
		exit 0
	fi
	sleep 1
	i=$((i + 1))
done
echo "fp2-wifi: ERROR: config written, but wlan0 has no IPv4 address after 20s" >&2
# Say WHY where wpa_supplicant knows (found on hardware: an SSID typo and a
# wrong passphrase both looked identical from here without this).
state="$(wpa_cli -i wlan0 status 2>/dev/null | sed -n 's/^wpa_state=//p')"
case "$state" in
SCANNING | INACTIVE)
	echo "  wpa_state=$state: network not found - SSID typo, or out of range?" >&2 ;;
ASSOCIATING | ASSOCIATED | 4WAY_HANDSHAKE | GROUP_HANDSHAKE | DISCONNECTED)
	echo "  wpa_state=$state: network found but not joined - wrong passphrase?" >&2 ;;
COMPLETED)
	echo "  wpa_state=COMPLETED: joined, but no DHCP lease yet - router/DHCP problem?" >&2 ;;
'')
	echo "  wpa_supplicant not answering - is it running? (ps | grep wpa_supplicant)" >&2 ;;
*)
	echo "  wpa_state=$state" >&2 ;;
esac
exit 3
