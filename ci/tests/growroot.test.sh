#!/usr/bin/env bash
# Behavioural test for aports/fp2-server/growroot.sh - the boot-time fallback
# that grows / to fill its partition. Real hardware: pmOS's initramfs grew the
# root *partition* to ~25 GiB but left the ext4 filesystem at the image's
# 484 MB (its resize2fs ran and changed nothing), so the first content push
# hit "No space left on device". A fake /proc/mounts and a fake resize2fs let
# this run on macOS with no block devices at all.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=lib/assert.sh
. lib/assert.sh

growroot="$(cd ../.. && pwd)/aports/fp2-server/growroot.sh"
# Explicit template: macOS mktemp without one ignores $TMPDIR and uses
# /var/folders/.../T/, which the Claude Code sandbox cannot write to.
work="$(mktemp -d "${TMPDIR:-/tmp}/growroot.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# Fake resize2fs: records its arguments, exits with $FAKE_RESIZE2FS_RC.
cat >"$work/resize2fs" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$work/resize2fs_calls"
exit "\${FAKE_RESIZE2FS_RC:-0}"
EOF
chmod +x "$work/resize2fs"

run_growroot() {
	rm -f "$work/resize2fs_calls"
	GROWROOT_PROC_MOUNTS="$work/mounts" GROWROOT_RESIZE2FS="$work/resize2fs" \
		sh "$growroot"
}
calls() { cat "$work/resize2fs_calls" 2>/dev/null || echo "(not called)"; }

echo "=== root on a block device: resize2fs is run on exactly that device ==="
cat >"$work/mounts" <<'EOF'
/dev/loop0p2 / ext4 rw,relatime 0 0
proc /proc proc rw,nosuid,nodev,noexec,relatime 0 0
/dev/loop0p1 /boot ext2 rw,nosuid,nodev,noexec,relatime 0 0
tmpfs /var/log tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k 0 0
EOF
assert_status 0 "exits 0 when resize2fs succeeds" run_growroot
assert_eq "$(calls)" "/dev/loop0p2" "resize2fs called once, on the root device only"

echo "=== several / entries (e.g. initramfs rootfs listed first): the last one wins ==="
cat >"$work/mounts" <<'EOF'
rootfs / rootfs rw 0 0
/dev/loop0p2 / ext4 rw,relatime 0 0
EOF
run_growroot
assert_eq "$(calls)" "/dev/loop0p2" "the mounted-over rootfs entry is ignored"

echo "=== root not on a /dev block device: refused, resize2fs never run ==="
printf 'overlay / overlay rw 0 0\n' >"$work/mounts"
assert_status 1 "exits non-zero for a non-block-device root" run_growroot
assert_eq "$(calls)" "(not called)" "resize2fs not run on a non-block-device root"

echo "=== resize2fs failure is propagated, not swallowed ==="
printf '/dev/loop0p2 / ext4 rw 0 0\n' >"$work/mounts"
export FAKE_RESIZE2FS_RC=1
assert_status 1 "exits non-zero when resize2fs fails" run_growroot
unset FAKE_RESIZE2FS_RC

assert_report
