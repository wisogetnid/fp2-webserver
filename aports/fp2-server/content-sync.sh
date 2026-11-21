#!/bin/sh
# fp2-server content-sync: fetch and unpack the site content tarball,
# ETag-conditional. Installed under two names - /usr/libexec/fp2-server/
# content-sync.sh, run at boot by the content-sync OpenRC oneshot (the
# recovery path: after a power cut or reflash, the device returns to current
# content unattended), and /usr/bin/fp2-sync, the same script invoked on
# demand over SSH (the publish path). One script, two entry points, so
# behaviour never drifts between the two - see docs/ideas/fp2-appliance.md.
#
# No polling timer calls this: the device performs no writes in steady state.
set -eu

# CONTENT_SYNC_CONFD lets ci/tests/content-sync.test.sh point this at a
# fixture file instead of a real system path - overriding it changes nothing
# about the shipped behaviour, since the default is exactly the installed
# path.
# shellcheck source=content-sync.confd
. "${CONTENT_SYNC_CONFD:-/etc/conf.d/content-sync}"

: "${CONTENT_URL:?CONTENT_URL must be set in /etc/conf.d/content-sync}"
WEBROOT="${CONTENT_WEBROOT:-/var/www/localhost/htdocs}"
ETAG_FILE="${CONTENT_ETAG_FILE:-/var/lib/fp2-server/content.etag}"

mkdir -p "$(dirname "$ETAG_FILE")"

# Explicit templates: on the device TMPDIR is unset, so this is plain /tmp as
# before. They exist for ci/tests/content-sync.test.sh on macOS, where a bare
# `mktemp` ignores $TMPDIR and uses /var/folders/.../T/ - which the Claude
# Code sandbox can't write to.
tmp_tar="$(mktemp "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
tmp_headers="$(mktemp "${TMPDIR:-/tmp}/content-sync.XXXXXX")"
cleanup() { rm -f "$tmp_tar" "$tmp_headers"; }
trap cleanup EXIT

if [ -s "$ETAG_FILE" ]; then
	http_code="$(curl -sS -w '%{http_code}' -o "$tmp_tar" -D "$tmp_headers" \
		-H "If-None-Match: $(cat "$ETAG_FILE")" "$CONTENT_URL")"
else
	http_code="$(curl -sS -w '%{http_code}' -o "$tmp_tar" -D "$tmp_headers" \
		"$CONTENT_URL")"
fi

case "$http_code" in
200)
	new_etag="$(awk -F': ' 'tolower($1) == "etag" { print $2 }' "$tmp_headers" | tr -d '\r\n')"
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
