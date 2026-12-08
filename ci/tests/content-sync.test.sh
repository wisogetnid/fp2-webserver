#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/content-sync.sh, against a local
# mock HTTP server - no chroot, no pmbootstrap, no network. Exercises the
# actual ETag-conditional logic end to end: a real `curl` request against a
# real (if tiny) HTTP server, real tar extraction, real file removal.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh

content_sync="$(cd ../.. && pwd)/aports/fp2-server/content-sync.sh"
# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
port=18532

server_pid=""
cleanup() {
	if [ -n "$server_pid" ]; then
		kill "$server_pid" 2>/dev/null || true
		wait "$server_pid" 2>/dev/null || true
	fi
	rm -rf "$work"
}
trap cleanup EXIT

webroot="$work/webroot"
etag_file="$work/content.etag"
control_file="$work/control"
seen_header_file="$work/seen_if_none_match"
confd="$work/confd"

cat >"$confd" <<EOF
CONTENT_URL="http://127.0.0.1:$port/content.tar.gz"
CONTENT_WEBROOT="$webroot"
CONTENT_ETAG_FILE="$etag_file"
EOF

# 404, not empty: the health-check poll below just needs a connection to
# succeed, and a body-less status avoids the mock server logging a traceback
# for a control file that doesn't name a body file yet.
printf '404\n\n\n' >"$control_file"
# `mise exec --` (not bare `python3`): this repo's mise.toml is where python
# is pinned, and a backgrounded process doesn't reliably inherit an activated
# shell's PATH shims - README.md documents this as the standard way to run a
# one-off command against a mise-managed tool.
MOCK_CONTROL_FILE="$control_file" MOCK_SEEN_IF_NONE_MATCH_FILE="$seen_header_file" \
	mise exec -- python3 fixtures/mock_http_server.py "$port" &
server_pid=$!

# Give the server a moment to bind before the first request.
for _ in 1 2 3 4 5 6 7 8 9 10; do
	if curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then
		break
	fi
	sleep 0.2
done

run_sync() {
	CONTENT_SYNC_CONFD="$confd" sh "$content_sync"
}

# --- v1 tarball: two files, so scenario 3 can prove removal, not just overlay ---
mkdir -p "$work/src_v1/site"
echo "<h1>v1</h1>" >"$work/src_v1/site/index.html"
echo "old page, should be gone after v2" >"$work/src_v1/site/old.html"
tar -C "$work/src_v1" -czf "$work/v1.tar.gz" site

# --- v2 tarball: index.html changed, old.html removed ---
mkdir -p "$work/src_v2/site"
echo "<h1>v2</h1>" >"$work/src_v2/site/index.html"
tar -C "$work/src_v2" -czf "$work/v2.tar.gz" site

echo "=== scenario 1: first fetch (200) populates webroot and records ETag ==="
printf '200\n"v1etag"\n%s\n' "$work/v1.tar.gz" >"$control_file"
run_sync
assert_eq "$(cat "$webroot/site/index.html" 2>/dev/null || true)" "<h1>v1</h1>" "webroot has v1 index.html"
assert_eq "$(cat "$etag_file" 2>/dev/null || true)" '"v1etag"' "ETag file records v1's ETag"

echo "=== scenario 2: unchanged (304) - webroot must be left alone ==="
printf '304\n\n\n' >"$control_file"
run_sync
assert_eq "$(cat "$seen_header_file")" '"v1etag"' "second request actually sent If-None-Match: v1's ETag"
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v1</h1>" "304 leaves webroot untouched"
assert_eq "$(cat "$webroot/site/old.html")" "old page, should be gone after v2" "304 leaves old.html untouched too"

echo "=== scenario 3: changed content (200, new ETag) - mirrors, doesn't accumulate ==="
printf '200\n"v2etag"\n%s\n' "$work/v2.tar.gz" >"$control_file"
run_sync
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v2</h1>" "webroot updated to v2 index.html"
assert_eq "$([ -e "$webroot/site/old.html" ] && echo present || echo gone)" "gone" "old.html removed, not just left alongside the new content"
assert_eq "$(cat "$etag_file")" '"v2etag"' "ETag file updated to v2's ETag"

echo "=== scenario 4: server error - fails loudly, does not touch existing content ==="
printf '500\n\n\n' >"$control_file"
assert_status 1 "HTTP 500 makes content-sync exit non-zero" run_sync
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v2</h1>" "a failed fetch leaves the last-good content in place"

echo "=== scenario 5: redirected URL (302 -> 200) - followed, final ETag recorded ==="
# GitHub release-asset and archive URLs answer 302 to a CDN; without -L,
# content-sync treated that as "unexpected HTTP 302" and never fetched.
mkdir -p "$work/src_v3/site"
echo "<h1>v3</h1>" >"$work/src_v3/site/index.html"
tar -C "$work/src_v3" -czf "$work/v3.tar.gz" site
redirect_confd="$work/confd_redirect"
sed "s|/content.tar.gz|/redirect|" "$confd" >"$redirect_confd"
printf '200\n"v3etag"\n%s\n' "$work/v3.tar.gz" >"$control_file"
CONTENT_SYNC_CONFD="$redirect_confd" sh "$content_sync" || true
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v3</h1>" "redirect followed: webroot updated to v3"
assert_eq "$(cat "$etag_file")" '"v3etag"' "ETag comes from the final response, not the redirect's decoy"

echo "=== scenario 6: URL argument overrides CONTENT_URL (mise run content:pull <url>) ==="
mkdir -p "$work/src_v4/site"
echo "<h1>v4</h1>" >"$work/src_v4/site/index.html"
tar -C "$work/src_v4" -czf "$work/v4.tar.gz" site
other_url="http://127.0.0.1:$port/other.tar.gz"
printf '200\n"v4etag"\n%s\n' "$work/v4.tar.gz" >"$control_file"
# The mock serves any path, so the webroot alone can't prove which URL was
# fetched - the script's own log line names it.
out="$(CONTENT_SYNC_CONFD="$confd" sh "$content_sync" "$other_url")"
echo "$out"
assert_eq "$(echo "$out" | grep -c "from $other_url")" "1" "fetched the argument URL, not CONTENT_URL"
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v4</h1>" "webroot updated from the URL argument"
assert_eq "$(cat "$seen_header_file")" "" "no If-None-Match sent: the stored ETag belongs to another URL"
assert_eq "$(cat "$etag_file")" '"v4etag"' "ETag file records the argument URL's ETag"

echo "=== scenario 7: same URL argument again - conditional (304) ==="
printf '304\n\n\n' >"$control_file"
CONTENT_SYNC_CONFD="$confd" sh "$content_sync" "$other_url"
assert_eq "$(cat "$seen_header_file")" '"v4etag"' "If-None-Match sent: same URL as the stored ETag"
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v4</h1>" "304 leaves webroot untouched"

echo "=== scenario 8: back to CONTENT_URL - the other URL's ETag isn't reused ==="
printf '200\n"v2etag-again"\n%s\n' "$work/v2.tar.gz" >"$control_file"
run_sync
assert_eq "$(cat "$seen_header_file")" "" "no If-None-Match sent after switching URLs"
assert_eq "$(cat "$webroot/site/index.html")" "<h1>v2</h1>" "webroot updated from CONTENT_URL"

echo "=== scenario 9: response without ETag - no stale ETag left behind ==="
printf '200\n\n%s\n' "$work/v4.tar.gz" >"$control_file"
run_sync
assert_eq "$([ -e "$etag_file" ] && echo present || echo gone)" "gone" "ETag file removed when the new content has none"

echo "=== scenario 10: no CONTENT_URL and no argument - fails before fetching ==="
empty_confd="$work/confd_empty"
sed 's|^CONTENT_URL=.*|CONTENT_URL=""|' "$confd" >"$empty_confd"
assert_status 1 "empty CONTENT_URL without an argument exits non-zero" \
	env CONTENT_SYNC_CONFD="$empty_confd" sh "$content_sync"

assert_report
