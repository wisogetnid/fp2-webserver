#!/bin/sh
# Replace the FP2's website with a static-site tarball over SSH. Asks for the
# device user's sudo password once.
# Usage: scripts/content-push.sh <tarball> [target=user@fairphone-fp2.local]
# Normally run as `mise run content:push <tarball> [target]`.
#
# Manual publish path. content-sync is not enabled at boot for now (see
# aports/fp2-server/fp2-server.post-install), so nothing overwrites what
# this pushed; if the boot-time pull is re-enabled with a CONTENT_URL set,
# that fetch would replace it (see docs/ideas/fp2-appliance.md).
# Mirrors content-sync.sh's own semantics: extract to a staging dir first,
# and only clear + replace the webroot once extraction succeeded, so a bad
# upload never leaves the site empty.
set -eu
tarball="${1:-}"
target="${2:-user@fairphone-fp2.local}"
webroot=/var/www/localhost/htdocs
remote_file=fp2-content-push.tgz

[ -n "$tarball" ] && [ -f "$tarball" ] || { echo "ERROR: ${tarball:-<tarball>} not found" >&2; exit 1; }
# Preflight, before anything touches the device: without a top-level
# index.html, nginx answers 403 for / - and the live site would already be
# gone. Covered by ci/tests/content-push-task.test.sh.
tar -tzf "$tarball" | grep -qxE '(\./)?index\.html' || {
	echo "ERROR: $tarball has no top-level index.html - not a site tarball, refusing to push" >&2
	exit 1
}

echo "uploading $(du -h "$tarball" | cut -f1) to $target ..."
ssh "$target" "cat > $remote_file" <"$tarball"

# Runs as root on the device, as `sudo sh -c '<script>' sh <file>`: the
# script must contain no single quotes. The file path is $1, expanded by the
# remote user's shell ($PWD = their home, where the upload landed).
install_script="set -e
staging=\$(mktemp -d)
trap \"rm -rf \$staging\" EXIT
tar -xzf \"\$1\" -C \$staging
find $webroot -mindepth 1 -delete
cp -a \$staging/. $webroot/
# The stored ETag described the content just replaced: drop it, so a later
# content:pull fetches its URL again instead of answering 304 and leaving
# this push in place.
rm -f /var/lib/fp2-server/content.etag /var/lib/fp2-server/content.etag.url"
# -t: sudo needs a terminal to ask for the password.
ssh -t "$target" "sudo sh -c '$install_script' sh \"\$PWD/$remote_file\"; rc=\$?; rm -f $remote_file; exit \$rc"

# Verify the value, not the exit code: the site must actually answer 200.
host="${target#*@}"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://$host/" || true)"
if [ "$code" = 200 ]; then
	echo "published: http://$host/ answers 200"
else
	echo "ERROR: http://$host/ answered '$code' after the push, expected 200" >&2
	exit 1
fi
