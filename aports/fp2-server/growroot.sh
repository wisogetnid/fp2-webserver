#!/bin/sh
# Grow the root filesystem to fill its partition. Run every boot by the
# fp2-growroot OpenRC service; a no-op (resize2fs: "Nothing to do!") once /
# already fills the partition, which is every boot after the first.
#
# Why this exists: pmOS's initramfs is supposed to do this, and on real
# hardware it grew the root *partition* (loop0p2, inside userdata) to
# ~25 GiB - but its resize2fs, run ~0.2s later, changed nothing (dmesg: only
# the version banner, no "now N blocks long"), leaving the ext4 filesystem at
# the image's 484 MB. The first 80 MB content push then failed with "No space
# left on device". Best guess, unconfirmed: the kernel hadn't picked up the
# new loop0p2 size yet - the same nested-loop-partition unreliability
# ci/verify-image.sh works around. Running resize2fs from the booted system,
# well after that, worked first time by hand (484 MB -> 24.8 GB, online).
# If the new size still isn't visible here, this is a no-op and the next
# boot grows it instead.
#
# GROWROOT_PROC_MOUNTS / GROWROOT_RESIZE2FS exist only so
# ci/tests/growroot.test.sh can run this with a fake mount table and a fake
# resize2fs - same pattern as content-sync.sh's CONTENT_SYNC_CONFD. The
# defaults are exactly the installed behaviour.
set -eu

proc_mounts="${GROWROOT_PROC_MOUNTS:-/proc/mounts}"
resize2fs="${GROWROOT_RESIZE2FS:-resize2fs}"

# Last "/" entry, not the first: a mounted-over initramfs `rootfs` can be
# listed ahead of the real root.
root_dev="$(awk '$2 == "/" { d = $1 } END { print d }' "$proc_mounts")"

case "$root_dev" in
/dev/*) ;;
*)
	echo "growroot: root is '$root_dev', not a /dev block device - not resizing" >&2
	exit 1
	;;
esac

# Online grow: ext4 supports growing while mounted, no unmount or reboot.
"$resize2fs" "$root_dev"
