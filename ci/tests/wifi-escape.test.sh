#!/usr/bin/env bash
# Regression test for ci/lib/wifi-escape.sh - specifically the double-escaping
# bug found by hand-testing during development (see that file's own header
# and ci/build-image.sh's "wifi" group). Every case here does a byte-exact
# round trip: escape the value, splice it into a real `sed` substitution,
# then confirm the file's actual content equals the original input.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh
# shellcheck source=../lib/wifi-escape.sh
. ../lib/wifi-escape.sh

roundtrip() {
	value="$1"
	# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
	# /var/folders/.../T/, which the Claude Code sandbox can't write to.
	f="$(mktemp "${TMPDIR:-/tmp}/wifi-escape.XXXXXX")"
	printf 'X=PLACEHOLDER\n' >"$f"
	escaped="$(escape_for_sed_replacement "$value")"
	sed -i.bak -e "s/PLACEHOLDER/${escaped}/" "$f" && rm -f "$f.bak"
	got="$(sed -n 's/^X=//p' "$f")"
	rm -f "$f"
	assert_eq "$got" "$value" "round-trip: [$value]"
}

roundtrip "PlainSSID"
roundtrip "SSID with spaces"
roundtrip "SSID/with/slashes"
roundtrip "SSID&with&ampersands"
roundtrip 'SSID\with\backslashes'
roundtrip 'weird/&\combo'
roundtrip "$(printf 'a%.0s' $(seq 1 64))" # a 64-hex-char-shaped PSK
roundtrip ""

assert_report
