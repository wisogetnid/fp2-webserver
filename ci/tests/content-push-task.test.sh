#!/usr/bin/env bash
# Regression test for the `content:push` mise task (scripts/content-push.sh). Only the
# local preflight is tested here - the upload itself needs a real device.
# What matters is that a tarball which isn't a site (no top-level
# index.html) is refused BEFORE anything reaches the phone: pushing one would
# wipe the live webroot and leave nginx answering 403.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh
repo_root="$(cd ../.. && pwd)"

# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/content-push.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# A fake `ssh` first on PATH: records that it was called and does nothing
# else, so the test can prove the preflight stops before any connection.
mkdir -p "$work/bin"
cat >"$work/bin/ssh" <<EOF
#!/bin/sh
echo called >>"$work/ssh_calls"
EOF
chmod +x "$work/bin/ssh"

run_push() {
	(cd "$repo_root" && PATH="$work/bin:$PATH" mise run content:push -- "$@")
}

echo "=== tarball without a top-level index.html is refused, no ssh ==="
mkdir -p "$work/notasite/sub"
echo "<h1>nested</h1>" >"$work/notasite/sub/index.html"
tar -C "$work/notasite" -czf "$work/notasite.tar.gz" .
assert_status 1 "content:push exits non-zero for a non-site tarball" run_push "$work/notasite.tar.gz"
assert_eq "$([ -e "$work/ssh_calls" ] && echo called || echo none)" "none" "ssh never invoked for a non-site tarball"

echo "=== missing tarball file is refused, no ssh ==="
assert_status 1 "content:push exits non-zero for a missing file" run_push "$work/does-not-exist.tar.gz"
assert_eq "$([ -e "$work/ssh_calls" ] && echo called || echo none)" "none" "ssh never invoked for a missing file"

echo "=== positive control: a real site tarball gets past preflight to ssh ==="
# Without this, both refusals above would also "pass" if the task didn't
# exist at all (mise run exits non-zero for an unknown task). The fake ssh
# doesn't upload anything, so the task's own post-push HTTP check fails -
# only the fact that ssh was reached is asserted here.
mkdir -p "$work/site"
echo "<h1>home</h1>" >"$work/site/index.html"
tar -C "$work/site" -czf "$work/site.tar.gz" .
run_push "$work/site.tar.gz" 127.0.0.1:1 >/dev/null 2>&1 || true
assert_eq "$([ -e "$work/ssh_calls" ] && echo called || echo none)" "called" "a site tarball reaches the upload step"

assert_report
