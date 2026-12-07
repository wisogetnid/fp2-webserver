#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/status-json.sh. The ETag it reports
# comes straight from content-sync's ETag file, which stores the header value
# verbatim - and per RFC 9110 an ETag is itself a quoted string ("abc", or
# W/"abc" for a weak one). Wrapping that in another pair of quotes without
# escaping produced `"content_etag":""abc""`, which no JSON parser accepts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh

status_json="$(cd ../.. && pwd)/aports/fp2-server/status-json.sh"
# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/status-json.XXXXXX")"
trap 'rm -rf "$work"' EXIT

printf '12345.67 890.12\n' >"$work/uptime"

# Prints the content_etag field as parsed by a real JSON parser, or
# INVALID_JSON if the file doesn't parse at all.
run_and_read_etag() {
	STATUS_JSON_DIR="$work/run" STATUS_JSON_UPTIME_FILE="$work/uptime" \
		CONTENT_ETAG_FILE="$work/etag" sh "$status_json"
	mise exec -- python3 -I -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except ValueError:
    print("INVALID_JSON"); sys.exit()
print("null" if d["content_etag"] is None else d["content_etag"])
print(d["uptime_seconds"])
' "$work/run/status.json"
}

echo "=== no ETag file yet: content_etag is null ==="
rm -f "$work/etag"
assert_eq "$(run_and_read_etag)" "$(printf 'null\n12345')" "missing ETag file -> null, uptime truncated to whole seconds"

echo "=== strong ETag (quoted, as servers send it) ==="
printf '%s' '"v1etag"' >"$work/etag"
assert_eq "$(run_and_read_etag | head -1)" '"v1etag"' "strong ETag round-trips through JSON verbatim"

echo "=== weak ETag ==="
printf '%s' 'W/"abc"' >"$work/etag"
assert_eq "$(run_and_read_etag | head -1)" 'W/"abc"' "weak ETag round-trips through JSON verbatim"

echo "=== backslash in ETag ==="
printf '%s' '"a\b"' >"$work/etag"
assert_eq "$(run_and_read_etag | head -1)" '"a\b"' "backslash is escaped, not interpreted"

assert_report
