#!/bin/sh
# Writes status.json to a tmpfs path under /run - periodic telemetry that
# costs no flash writes, matching content-sync's own hands-off-eMMC posture.
# nginx serves it directly via an alias (see nginx-fp2-server.conf); nothing
# scrapes it automatically (per docs/ideas/fp2-appliance.md's "Not Doing":
# prometheus-node-exporter was dropped because nothing would scrape it - this
# answers the same questions by loading the page instead).
set -eu

out_dir=/run/fp2-server
etag_file="${CONTENT_ETAG_FILE:-/var/lib/fp2-server/content.etag}"

mkdir -p "$out_dir"

if [ -s "$etag_file" ]; then
	content_etag="\"$(cat "$etag_file")\""
else
	content_etag="null"
fi

tmp="$out_dir/.status.json.tmp"
printf '{"uptime_seconds":%s,"content_etag":%s,"generated_at":"%s"}\n' \
	"$(awk '{ print int($1) }' /proc/uptime)" \
	"$content_etag" \
	"$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
	>"$tmp"
mv "$tmp" "$out_dir/status.json"
