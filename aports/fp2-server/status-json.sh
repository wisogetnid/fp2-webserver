#!/bin/sh
# Writes status.json to a tmpfs path under /run - periodic telemetry that
# costs no flash writes, matching content-sync's own hands-off-eMMC posture.
# nginx serves it directly via an alias (see nginx-fp2-server.conf); nothing
# scrapes it automatically (per docs/ideas/fp2-appliance.md's "Not Doing":
# prometheus-node-exporter was dropped because nothing would scrape it - this
# answers the same questions by loading the page instead).
set -eu

# STATUS_JSON_DIR / STATUS_JSON_UPTIME_FILE exist only so
# ci/tests/status-json.test.sh can run this on macOS (no /run, no
# /proc/uptime) - same pattern as content-sync.sh's CONTENT_SYNC_CONFD. The
# defaults are exactly the installed behaviour.
out_dir="${STATUS_JSON_DIR:-/run/fp2-server}"
uptime_file="${STATUS_JSON_UPTIME_FILE:-/proc/uptime}"
etag_file="${CONTENT_ETAG_FILE:-/var/lib/fp2-server/content.etag}"

mkdir -p "$out_dir"

if [ -s "$etag_file" ]; then
	# JSON-escape before quoting: an ETag is itself a quoted string ("abc",
	# W/"abc"), stored verbatim by content-sync, so its own quotes (and any
	# backslash) must be escaped or the output isn't valid JSON - see
	# ci/tests/status-json.test.sh. Backslash first, so the backslashes the
	# quote substitution inserts aren't doubled again.
	content_etag="\"$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' "$etag_file")\""
else
	content_etag="null"
fi

tmp="$out_dir/.status.json.tmp"
printf '{"uptime_seconds":%s,"content_etag":%s,"generated_at":"%s"}\n' \
	"$(awk '{ print int($1) }' "$uptime_file")" \
	"$content_etag" \
	"$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
	>"$tmp"
mv "$tmp" "$out_dir/status.json"
