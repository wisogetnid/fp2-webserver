#!/bin/sh
# fp2-server content-sync: fetch and unpack the site content tarball,
# ETag-conditional. Installed under two names - /usr/libexec/fp2-server/
# content-sync.sh, run at boot by the content-sync OpenRC oneshot (the
# recovery path: after a power cut or reflash, the device returns to current
# content unattended), and /usr/bin/fp2-sync, the same script invoked on
# demand over SSH (the publish path). One script, two entry points, so
# behaviour never drifts between the two - see docs/ideas/fp2-appliance.md.
# The OpenRC service is currently NOT enabled at boot (see
# fp2-server.post-install) - both entry points are manual for now.
#
# No polling timer calls this: the device performs no writes in steady state.
#
# Usage: content-sync.sh [url] - an optional URL overrides CONTENT_URL for
# this one run (`mise run content:pull <url>` from the Mac).
set -eu

# CONTENT_SYNC_CONFD lets ci/tests/content-sync.test.sh point this at a
# fixture file instead of a real system path - overriding it changes nothing
# about the shipped behaviour, since the default is exactly the installed
# path.
# shellcheck source=content-sync.confd
. "${CONTENT_SYNC_CONFD:-/etc/conf.d/content-sync}"

if [ $# -gt 0 ]; then
	CONTENT_URL="$1"
fi
: "${CONTENT_URL:?CONTENT_URL must be set in /etc/conf.d/content-sync, or passed as an argument}"
WEBROOT="${CONTENT_WEBROOT:-/var/www/localhost/htdocs}"
ETAG_FILE="${CONTENT_ETAG_FILE:-/var/lib/fp2-server/content.etag}"
# The URL the stored ETag came from. An ETag only means something for the URL
# that sent it: after pulling from another URL (or the confd one changed),
# the stored one must not turn the next fetch into a false 304.
ETAG_URL_FILE="$ETAG_FILE.url"

mkdir -p "$(dirname "$ETAG_FILE")"

# Explicit templates: on the device TMPDIR is unset, so this is plain /tmp as
# before. They exist for ci/tests/content-sync.test.sh on macOS, where a bare
# `mktemp` ignores $TMPDIR and uses /var/folders/.../T/ - which the Claude
# Code sandbox can't write to.
tmp_tar="$(mktemp "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
tmp_headers="$(mktemp "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
cleanup() { rm -f "$tmp_tar" "$tmp_headers"; }
trap cleanup EXIT

# -L: GitHub release-asset and archive URLs answer 302 to a CDN, which
# without it surfaced as "unexpected HTTP 302" (ci/tests/content-sync.test.sh
# scenario 5). %{http_code} is then the final response's code.
#
# Timeouts: this runs at boot, ordered before nginx, so an unbounded curl on
# a half-up link or a stalled DNS lookup would hang the boot - the same class
# of silent hang wlan0-hooks.sh exists to bound. On timeout curl exits
# non-zero and this script fails loudly, leaving the last-good content.
if [ -s "$ETAG_FILE" ] && [ "$(cat "$ETAG_URL_FILE" 2>/dev/null || true)" = "$CONTENT_URL" ]; then
	http_code="$(curl -sSL --connect-timeout 15 --max-time 300 \
		-w '%{http_code}' -o "$tmp_tar" -D "$tmp_headers" \
		-H "If-None-Match: $(cat "$ETAG_FILE")" "$CONTENT_URL")"
else
	http_code="$(curl -sSL --connect-timeout 15 --max-time 300 \
		-w '%{http_code}' -o "$tmp_tar" -D "$tmp_headers" \
		"$CONTENT_URL")"
fi

case "$http_code" in
200)
	# With -L, -D holds every response's headers in order. Reset at each
	# status line so only the final 200's ETag counts - never one left over
	# from a redirect hop when the final response has none.
	new_etag="$(awk -F': ' '/^HTTP\// { e = "" } tolower($1) == "etag" { e = $2 } END { print e }' "$tmp_headers" | tr -d '\r\n')"
	tmp_extract="$(mktemp -d "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
	trap 'rm -rf "$tmp_extract"; cleanup' EXIT
	tar -xzf "$tmp_tar" -C "$tmp_extract"
	mkdir -p "$WEBROOT"
	# Clear the webroot first: this is a mirror of the tarball, not an
	# accumulation of every version ever published.
	find "$WEBROOT" -mindepth 1 -delete
	cp -a "$tmp_extract"/. "$WEBROOT"/
	if [ -n "$new_etag" ]; then
		printf '%s' "$new_etag" >"$ETAG_FILE"
		printf '%s' "$CONTENT_URL" >"$ETAG_URL_FILE"
	else
		# No ETag for this content: keeping the old one would make the next
		# fetch conditional on content that's no longer what's served.
		rm -f "$ETAG_FILE" "$ETAG_URL_FILE"
	fi
	echo "content-sync: updated $WEBROOT from $CONTENT_URL (etag=${new_etag:-none})"
	;;
304)
	echo "content-sync: $CONTENT_URL unchanged (ETag matches) - nothing to do"
	;;
*)
	echo "content-sync: ERROR unexpected HTTP $http_code from $CONTENT_URL" >&2
	exit 1
	;;
esac
