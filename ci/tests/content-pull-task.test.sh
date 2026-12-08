#!/usr/bin/env bash
# Regression test for the `content:pull` mise task (scripts/content-pull.sh).
# The fetch itself runs on the device (covered by content-sync.test.sh); here
# only what the task sends over SSH, and what it refuses to send, is tested.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh
repo_root="$(cd ../.. && pwd)"

# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/content-pull.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# A fake `ssh` first on PATH: records its arguments (one per line) and does
# nothing else. A fake `curl` keeps the task's post-pull HTTP check off the
# network; it answers 000, so every run below is allowed to exit non-zero.
mkdir -p "$work/bin"
cat >"$work/bin/ssh" <<EOF
#!/bin/sh
printf '%s\n' "\$@" >"$work/ssh_args"
EOF
printf '#!/bin/sh\nprintf 000\n' >"$work/bin/curl"
chmod +x "$work/bin/ssh" "$work/bin/curl"

run_pull() {
	rm -f "$work/ssh_args"
	(cd "$repo_root" && PATH="$work/bin:$PATH" mise run content:pull -- "$@") >/dev/null 2>&1
}
ssh_args() { [ -e "$work/ssh_args" ] && cat "$work/ssh_args" || echo "<ssh not called>"; }

echo "=== no URL: device pulls from its own CONTENT_URL ==="
run_pull --target user@127.0.0.1:1 || true
assert_eq "$(ssh_args)" "$(printf '%s\n' -t user@127.0.0.1:1 'sudo fp2-sync')" "ssh runs fp2-sync without a URL"

echo "=== URL argument: passed through, single-quoted ==="
run_pull https://example.com/site.tar.gz --target user@127.0.0.1:1 || true
assert_eq "$(ssh_args)" "$(printf '%s\n' -t user@127.0.0.1:1 "sudo fp2-sync 'https://example.com/site.tar.gz'")" "ssh runs fp2-sync with the URL"

echo "=== default target is the phone over Wi-Fi ==="
run_pull || true
assert_eq "$(ssh_args | sed -n 2p)" "user@fairphone-fp2.local" "default target"

echo "=== URL with a quote is refused, no ssh ==="
assert_status 1 "content:pull exits non-zero for a quoted URL" run_pull "https://example.com/a'b.tar.gz"
assert_eq "$(ssh_args)" "<ssh not called>" "ssh never invoked for a quoted URL"

echo "=== non-http URL is refused, no ssh ==="
assert_status 1 "content:pull exits non-zero for a file:// URL" run_pull "file:///etc/passwd"
assert_eq "$(ssh_args)" "<ssh not called>" "ssh never invoked for a non-http URL"

assert_report
