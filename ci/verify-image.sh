#!/usr/bin/env bash
# Verify the invariants ci/build-image.sh's design depends on, by inspecting the
# exported image directly - never by trusting pmbootstrap's own exit code or a
# log line's absence. See docs/experiments/01-pmbootstrap-in-ci.md's
# qemu-amd64 near-miss (a run that exited 0 having built the wrong device) and
# tasks/plan.md Decision 6: verify values, never exit codes.
#
# MUST use a read-only loop mount, never `pmbootstrap chroot` - see
# tasks/plan.md Decision 7. `--image` mutates the artifact while inspecting it
# (writes /in-pmbootstrap, rewrites /etc/resolv.conf and /etc/apk/repositories).
# `--rootfs` looks in the wrong place entirely: copy_ssh_keys() writes into the
# mounted *install blockdevice*, not the rootfs chroot, which never has the
# file on a perfectly good build.
#
# Usage: bash ci/verify-image.sh <export_folder> <expected_ssh_public_key_file>
set -euo pipefail

export_folder="$1"
expected_key="$2"

# pmbootstrap export writes symlinks, not copies - resolve before touching it.
# -m, not -f: this must fail with the clear message below, never with a silent
# `set -e` abort from readlink itself (see the exported-files loop further
# down for where that silent-abort failure mode was actually hit).
img="$(readlink -m "$export_folder/fairphone-fp2.img")"
[ -s "$img" ] || { echo "ERROR: $img is missing or empty" >&2; exit 1; }

mnt="$(mktemp -d)"
loop=""

cleanup() {
    # Best-effort: an assertion failing further down must not leave a mounted
    # loop device behind, or repeated local runs exhaust loop devices.
    if [ -n "$loop" ]; then
        sudo umount "$mnt" 2>/dev/null || true
        sudo losetup -d "$loop" 2>/dev/null || true
    fi
    rmdir "$mnt" 2>/dev/null || true
}
trap cleanup EXIT

# Bind the loop device directly to partition 2's byte range with
# --offset/--sizelimit, rather than `losetup -P` (partition-scan) plus mounting
# a ${loop}p2 sub-node. Found by hitting it directly, not by reasoning about
# it: under colima's nested virtualization, `losetup -P` created the base loop
# device fine but the kernel's p2 sub-node was not reliably openable
# ("fsconfig() failed: /dev/loop0p2: Can't open blockdev") - the same class of
# limitation Experiment 01 documented for pmbootstrap's own install
# (docs/experiments/01-pmbootstrap-in-ci.md). --offset/--sizelimit needs no
# sub-node at all, so there is nothing left for that race to break. Read the
# partition table directly with `parted` (already in ci/lib/setup.sh) rather
# than trusting any device node's view of it.
#
# The image is plain raw, not Android-sparse (fp2's deviceinfo does not set
# flash_sparse), and root is partition 2 per pmbootstrap's own install log
# ("format /dev/installp2 (pmOS_root, ext4)").
read -r part2_offset part2_size < <(
    sudo parted -s "$img" unit B print \
        | awk '$1 == 2 { gsub(/B/, "", $2); gsub(/B/, "", $4); print $2, $4 }'
)
[ -n "$part2_offset" ] && [ -n "$part2_size" ] || {
    echo "ERROR: could not read partition 2's offset/size from $img" >&2
    exit 1
}

# -r is read-only at the loop-device level, on top of the read-only mount
# below - belt and braces on an artifact nothing here is meant to modify.
loop="$(sudo losetup -fr --show --offset "$part2_offset" --sizelimit "$part2_size" "$img")"
sudo mount -o ro "$loop" "$mnt"

expected_fp="$(ssh-keygen -l -f "$expected_key" | awk '{print $2}')"
echo "expected SSH key fingerprint: $expected_fp"

# Everything below reads paths owned by uid 10000 (pmbootstrap's `user`
# account, per set_user in pmb/install/_install.py) or root. copy_ssh_keys()
# chmods ~/.ssh to 700, so this is a directory-traversal restriction, not just
# a file-read one - `sudo cat` on individual commands would not fix it. Run it
# all as one root shell instead. Values are passed as positional args, not
# exported env vars, so this has no dependency on sudo's env_reset policy.

sudo bash -s "$mnt" "$expected_fp" <<'ROOTSCRIPT'
set -euo pipefail
mnt="$1"
expected_fp="$2"

echo "--- authorized_keys fingerprint ---"
authorized_keys="$mnt/home/user/.ssh/authorized_keys"
[ -s "$authorized_keys" ] || {
    echo "ERROR: $authorized_keys is missing or empty - the SSH key was not copied into the image" >&2
    exit 1
}
# Fingerprint comparison, not string equality: whitespace or formatting
# differences in an otherwise-identical key must not cause a false failure.
actual_fp="$(ssh-keygen -l -f "$authorized_keys" | awk '{print $2}')"
echo "authorized_keys fingerprint: $actual_fp"
[ "$actual_fp" = "$expected_fp" ] || {
    echo "ERROR: authorized_keys fingerprint does not match the expected key" >&2
    exit 1
}

echo "--- account lockdown ---"
shadow="$mnt/etc/shadow"
root_line="$(grep '^root:' "$shadow")"
user_line="$(grep '^user:' "$shadow")"
case "$root_line" in
    'root:!:'*) : ;;
    *) echo "ERROR: root is not locked in /etc/shadow" >&2; exit 1 ;;
esac
case "$user_line" in
    'user:$6$'*) : ;;
    *) echo "ERROR: user's password hash is not \$6\$ (sha512crypt)" >&2; exit 1 ;;
esac
echo "root locked: yes; user password hash: \$6\$ (sha512crypt)"

echo "--- ssh host keys ---"
# Host keys are generated per device at first boot (see tasks/plan.md
# Decision 2, verified against pmbootstrap/openssh source) - a build-time host
# key would mean every flashed device shares the same fingerprint.
host_key="$(find "$mnt/etc/ssh" -maxdepth 1 -name 'ssh_host_*_key' -print -quit)"
if [ -n "$host_key" ]; then
    echo "ERROR: found a baked-in SSH host key: $host_key" >&2
    exit 1
fi
echo "no baked-in host keys, as expected (generated per-device at first boot)"

echo "--- apk repositories ---"
# Real hardware shipped with /mnt/pmbootstrap/packages/... here - a
# build-chroot-only path that breaks every on-device `apk update`.
# build-image.sh strips it after its last `chroot --image`; this asserts it.
repos="$mnt/etc/apk/repositories"
if grep -q '^/mnt/pmbootstrap' "$repos"; then
    echo "ERROR: $repos still lists pmbootstrap's local build repo:" >&2
    grep '^/mnt/pmbootstrap' "$repos" >&2
    exit 1
fi
echo "no local build repo in /etc/apk/repositories"

echo "--- content-sync not at boot ---"
# Content is published manually for now (fp2-server.post-install). Assert
# the service didn't sneak back into a runlevel, rather than trusting that.
for rl in boot default; do
    if [ -e "$mnt/etc/runlevels/$rl/content-sync" ] || [ -L "$mnt/etc/runlevels/$rl/content-sync" ]; then
        echo "ERROR: content-sync is enabled in the $rl runlevel - it should be manual-only" >&2
        exit 1
    fi
done
echo "content-sync not enabled in any runlevel"

echo "--- /var/log tmpfs service ---"
# An fstab line for this never survived pmbootstrap's own fstab generation
# (real hardware: tmpfs line absent, logs on eMMC). fp2-varlog replaces it;
# assert post-install actually put it in the boot runlevel.
[ -L "$mnt/etc/runlevels/boot/fp2-varlog" ] || {
    echo "ERROR: fp2-varlog is not enabled in the boot runlevel" >&2
    exit 1
}
echo "fp2-varlog enabled in boot runlevel"

echo "--- root filesystem grow service ---"
# Real hardware: the initramfs grew the root partition but left ext4 at the
# image's 484 MB, so the first content push ran out of space. fp2-growroot
# is the fallback; assert it's enabled and resize2fs is actually present.
[ -L "$mnt/etc/runlevels/boot/fp2-growroot" ] || {
    echo "ERROR: fp2-growroot is not enabled in the boot runlevel" >&2
    exit 1
}
# Skip a symlinked sbin dir: under merged /usr it may be an ABSOLUTE link,
# which on this loop mount resolves against the build runner's own /usr/sbin
# (which has resize2fs) - a false pass for an image that lacks it.
resize2fs_found=""
for d in "$mnt/usr/sbin" "$mnt/sbin"; do
    [ -L "$d" ] && continue
    [ -f "$d/resize2fs" ] && resize2fs_found="$d/resize2fs"
done
[ -n "$resize2fs_found" ] || {
    echo "ERROR: resize2fs not found in the image (e2fsprogs-extra missing?)" >&2
    exit 1
}
echo "fp2-growroot enabled in boot runlevel, resize2fs present"

echo "--- no Wi-Fi credential in the image ---"
# The image must never carry a Wi-Fi credential: the device gets one after
# flashing via `mise run wifi:set` (tasks/spec-wifi-post-flash.md), written
# by fp2-wifi - which therefore has to be present.
[ -x "$mnt/usr/bin/fp2-wifi" ] || {
    echo "ERROR: /usr/bin/fp2-wifi missing or not executable - no way to set up Wi-Fi after flashing" >&2
    exit 1
}
[ ! -e "$mnt/etc/wpa_supplicant/wpa_supplicant.conf" ] || {
    echo "ERROR: /etc/wpa_supplicant/wpa_supplicant.conf exists in the image - it must only be written on the device" >&2
    exit 1
}
# Belt and braces: any psk= line anywhere under /etc fails the build.
# -I skips binaries; -s hides unreadable-file noise. Values never printed.
psk_lines="$(grep -rIsnE '^[[:space:]]*psk=' "$mnt/etc" || true)"
if [ -n "$psk_lines" ]; then
    echo "ERROR: Wi-Fi credential found in the image (values not shown):" >&2
    printf '%s\n' "$psk_lines" | cut -d: -f1,2 >&2
    exit 1
fi
echo "fp2-wifi present; no wpa_supplicant.conf and no psk= line under /etc"

echo "--- resolv.conf (informational, not an assertion) ---"
# pmbootstrap copies the BUILD RUNNER's own /etc/resolv.conf into the image.
# Whether anything overwrites this at boot is not verified here - iteration 1
# has no hardware boot test (see docs/ideas/fp2-appliance.md's unchecked
# assumptions). Recorded so this is a known gap, not a silent one.
cat "$mnt/etc/resolv.conf" 2>/dev/null || echo "(no /etc/resolv.conf found)"
ROOTSCRIPT

echo "--- exported files ---"
# pmbootstrap's export.py `symlinks()` (pmb/commands/export.py) unconditionally
# symlinks EVERY export format it knows about - boot.img, vendor_boot.img,
# dtbo.img, uImage, uInitrd, the split {device}-boot.img/{device}-root.img,
# etc - regardless of whether this device's kernel/bootimg configuration
# actually produces that format. {device}-boot.img/-root.img, for instance,
# only exist for a `pmbootstrap install --split` build (`requires_split =
# flasher.get("split", False)` in _install.py; fp2's fastboot method does not
# set it), and uImage/uInitrd are legacy u-boot formats this kernel's bootimg
# packaging does not produce either. This was found by hitting it repeatedly,
# not by reading the source first: each fix that hardcoded one exempted name
# just uncovered the next dangling one, which is what showed the list was the
# wrong shape for this problem.
#
# The only artifact this pipeline actually depends on is the combined
# `{device}.img` - checked explicitly below. For every other listed export,
# a dangling symlink is expected and only a WARNING; an EXISTING-but-empty
# file is still a real failure (truncation/corruption, not an inapplicable
# format).
#
# This is the real target verification tasks/plan.md Decision 7 says belongs
# here, not in build-image.sh's closing `ls -l` (which is a listing, not a
# check, precisely because resolving these symlinks was found to be unreliable
# immediately after a successful export).
#
# `-not -name '.*'`: dotfiles under $export_folder are version-control
# plumbing (export/.gitkeep, keeping the otherwise-empty directory tracked
# in git - see .gitignore's own comment), not pmbootstrap export output.
# Hit exactly this for real: a fresh CI checkout includes .gitkeep in
# $export_folder before pmbootstrap ever touches it, and this loop flagged
# it as an "exists but is empty" failure meant for truncated artifacts, not
# an unrelated zero-byte marker file pmbootstrap never produced.
while IFS= read -r -d '' entry; do
    if [ -L "$entry" ]; then
        # -m (canonicalize-missing), not -f: a dangling symlink is an expected,
        # handled case here (see the comment above), and -f returns non-zero
        # when any path component doesn't exist - found by hitting it, not by
        # reading the man page first: `target="$(readlink -f ...)"` under
        # `set -e` was silently aborting the whole script with no error message
        # the moment it hit pmos-fairphone-fp2.zip's target, whose
        # chroot_buildroot_armv7 directory this build never creates. -m
        # resolves as far as it can and always exits 0, leaving the existence
        # check below to actually decide.
        target="$(readlink -m "$entry")"
    else
        target="$entry"
    fi
    if [ -e "$target" ]; then
        [ -s "$target" ] || {
            echo "ERROR: exported entry exists but is empty: $entry -> $target" >&2
            exit 1
        }
    else
        echo "NOTE: $(basename "$entry") is a dangling symlink - not a format this device/kernel produces (see comment above)"
    fi
done < <(find "$export_folder" -mindepth 1 -not -type d -not -name '.*' -print0)

# The one artifact this whole pipeline exists to produce - fail loudly and
# specifically if it is somehow the thing that is missing.
[ -s "$img" ] || { echo "ERROR: $img disappeared during verification" >&2; exit 1; }
echo "all exported entries checked ($(basename "$img") confirmed present and non-empty)"

echo "--- verify-image: all checks passed ---"
