#!/bin/sh
# Make the FP2 fetch its site tarball from a URL itself, over SSH. Asks for
# the device user's sudo password once.
# Usage: scripts/content-pull.sh [url] [target=user@fairphone-fp2.local]
# Normally run as `mise run content:pull [url] [--target <target>]`.
#
# Runs `fp2-sync` (aports/fp2-server/content-sync.sh) on the device: without
# a URL it pulls from CONTENT_URL in the device's /etc/conf.d/content-sync,
# with one it pulls from that URL for this run only. ETag-conditional either
# way, so an unchanged tarball is not downloaded again.
set -eu
url="${1:-}"
target="${2:-user@fairphone-fp2.local}"

# The URL ends up inside single quotes in the remote shell command, so it
# must not contain one; anything that isn't plain http(s) is refused before
# anything reaches the phone. Covered by ci/tests/content-pull-task.test.sh.
if [ -n "$url" ]; then
	case "$url" in
	*"'"* | *[[:space:]]*)
		echo "ERROR: URL must not contain quotes or whitespace: $url" >&2
		exit 1
		;;
	http://* | https://*) ;;
	*)
		echo "ERROR: URL must start with http:// or https://: $url" >&2
		exit 1
		;;
	esac
	remote_cmd="sudo fp2-sync '$url'"
else
	remote_cmd="sudo fp2-sync"
fi

# -t: sudo needs a terminal to ask for the password.
ssh -t "$target" "$remote_cmd"

# Verify the value, not the exit code: the site must actually answer 200.
host="${target#*@}"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://$host/" || true)"
if [ "$code" = 200 ]; then
	echo "published: http://$host/ answers 200"
else
	echo "ERROR: http://$host/ answered '$code' after the pull, expected 200" >&2
	exit 1
fi
