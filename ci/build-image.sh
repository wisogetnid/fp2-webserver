#!/usr/bin/env bash
# Build a fairphone-fp2 postmarketOS base image, non-interactively, from scratch.
#
# Replaces Experiment 01's four ci/stage*.sh scripts (see
# docs/experiments/01-pmbootstrap-in-ci.md). Runs on any Debian/Ubuntu host, not
# just GitHub Actions:
#
#   FP2_SSH_PUBKEY="$(cat ~/.ssh/fp2_ci.pub)" \
#   FP2_USER_PASSWORD="..." \
#   bash ci/build-image.sh [export_folder]
#
# NO `set -x` ANYWHERE IN THIS SCRIPT. Secrets are in scope throughout, and a
# traced shell would echo them into the job log.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

export_folder="${1:-$PWD/export}"
# Where the key ultimately needs to live for pmbootstrap to find it - but NOT
# written there until after init (see the ordering note above "init (device,
# ui, channel)" below). A staging copy is validated here instead, specifically
# so it never matches pmbootstrap's default ssh_key_glob (~/.ssh/*.pub) while
# init's wizard is running.
key_path="$HOME/.ssh/fp2_authorized.pub"
key_staging="$(mktemp -d)/fp2_pending_key.pub"

group() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::group::$*" || echo "--- $* ---"; }
endgroup() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::endgroup::" || true; }

# On a real dispatch (run 98197767840), an `apk add` failure surfaced only as
# pmbootstrap's own terse wrapper ("Command failed ... see
# ~/.local/var/pmbootstrap/log.txt") - the actual dependency-conflict detail
# never reached this script's stdout, so it never reached the CI log either,
# and was gone the moment the runner was torn down. Call this after any
# pmbootstrap invocation that can fail on a real apk error (build, install,
# chroot) so the next failure is diagnosable from the CI log alone.
dump_pmbootstrap_log() {
    local work
    work="$(pmbootstrap config work 2>/dev/null || true)"
    if [ -n "$work" ] && [ -f "$work/log.txt" ]; then
        echo "--- pmbootstrap log.txt (last 200 lines) ---" >&2
        tail -n 200 "$work/log.txt" >&2
    else
        echo "--- pmbootstrap log.txt not found at '$work/log.txt' ---" >&2
    fi
}

# ---------------------------------------------------------------------------
# Preflight - before apt, before the clone, before any chroot work.
#
# This guard is not belt-and-braces, it is load-bearing. pmbootstrap's
# copy_ssh_keys() returns silently when the key glob matches nothing, logging
# only "NOTE: Public SSH keys not found" (pmb/install/_install.py:300-307).
# Combined with a password nobody has, an unset secret would otherwise produce a
# brick that looks like a completely green build.
# ---------------------------------------------------------------------------
group "preflight"

if [ -z "${FP2_SSH_PUBKEY:-}" ] || [ -z "${FP2_USER_PASSWORD:-}" ]; then
    if [ "${FP2_ALLOW_THROWAWAY_IDENTITY:-}" = "1" ]; then
        # Local experimentation only, and opt-in by name so CI can never reach
        # it by accident. A throwaway identity must never be the fallback for a
        # missing secret in a real build.
        echo "FP2_ALLOW_THROWAWAY_IDENTITY=1: generating a throwaway identity."
        echo "The resulting image is for local testing and must not be flashed."
        tmp_key="$(mktemp -d)/throwaway"
        ssh-keygen -t ed25519 -N "" -f "$tmp_key" -C "fp2-throwaway" -q
        FP2_SSH_PUBKEY="$(cat "$tmp_key.pub")"
        FP2_USER_PASSWORD="$(openssl rand -hex 32)"
    else
        echo "ERROR: FP2_SSH_PUBKEY and FP2_USER_PASSWORD must both be set." >&2
        echo "  In CI they come from repository secrets, passed via 'env:'." >&2
        echo "  For local testing, set FP2_ALLOW_THROWAWAY_IDENTITY=1 instead." >&2
        echo "  Refusing to build: an image with no key and an unknown password" >&2
        echo "  is unreachable and unrecoverable." >&2
        exit 1
    fi
fi

# Validated here, in a scratch location - NOT yet at $key_path. Written, not
# echoed: printf rather than echo, and never as a command argument.
umask 077
printf '%s\n' "$FP2_SSH_PUBKEY" > "$key_staging"

# Validates the key and prints its fingerprint - safe to log, and it fails here
# on a malformed secret rather than after a two-minute build. Note the
# fingerprint line includes the key's comment, which is not masked by Actions:
# use a dedicated key with a neutral comment.
echo "SSH public key to be baked in:"
ssh-keygen -l -f "$key_staging"

endgroup

group "setup"
source ci/lib/setup.sh
endgroup

group "diagnostics"
echo "--- disk before build ---"
df -h
# pmbootstrap registers qemu binfmt itself ("Register qemu binfmt (arm)"), so no
# docker/setup-qemu-action equivalent is needed. This check is the early warning
# if a future runner image ever changes that; the fix is to register qemu-arm
# before the build.
echo "--- binfmt_misc ---"
if [ -d /proc/sys/fs/binfmt_misc ]; then
    ls /proc/sys/fs/binfmt_misc
else
    echo "binfmt_misc NOT present - the armv7 build will likely need explicit qemu setup"
fi
endgroup

# ---------------------------------------------------------------------------
# init MUST run before the key reaches ~/.ssh. See "register ssh key" below for
# why - the short version is: the key stays in $key_staging (outside pmbootstrap's
# default ssh_key_glob) until after this step, on purpose, and that was found to
# matter by actually hitting it, not just by reasoning about it.
# ---------------------------------------------------------------------------
group "init (device, ui, channel)"
source ci/lib/init.sh
endgroup

group "register ssh key"
# Only now does the key reach $HOME/.ssh - a location pmbootstrap's default
# ssh_key_glob (~/.ssh/*.pub) would have matched had it existed during init.
# This was verified to matter, not just theorised: an earlier version of this
# script staged the key at $key_path before init, and the wizard's SSH-keys
# confirm prompt fired ("Copy these public keys to the device? (y/n) [n]"),
# with our driver's generic handler accepting the default "n" - setting
# ssh_keys=False inside the fresh config. The explicit `config ssh_keys True`
# below happened to override that stale value, but relying on an override to
# fix a value that should never have been set wrong is exactly the kind of
# thing that breaks quietly if this step is ever "simplified" away. Keeping the
# key out of ~/.ssh until this point removes the dependency on the override
# entirely: with no matching file, init's SSH-keys prompt does not fire at all
# (see Experiment 01's documented conditional-prompt behaviour).
umask 077
mkdir -p "$HOME/.ssh"
cp "$key_staging" "$key_path"

# Point at this exact file. The default glob is ~/.ssh/*.pub, which would sweep
# in any other public key present on the host.
pmbootstrap config ssh_key_glob "$key_path"
pmbootstrap config ssh_keys True
echo "ssh_key_glob=$(pmbootstrap config ssh_key_glob) ssh_keys=$(pmbootstrap config ssh_keys)"
endgroup

group "fp2-server aport"
# aports/fp2-server (this repo) is not part of the pmaports checkout
# pmbootstrap manages until copied in here. That's sufficient on its own -
# confirmed by reading pmbootstrap's own source
# (pmb/core/pkgrepo.py:pkgrepo_iter_package_dirs), not assumed: it discovers
# packages by walking every configured aports path for any directory
# containing an APKBUILD, no registration/index required.
#
# $aports comes from ci/lib/init.sh, sourced above. Plain `cp`, not a symlink:
# pmbootstrap's own worktree stays untouched by this repo's git state, and a
# stale copy from a previous local run is simply overwritten.
cp -r aports/fp2-server "$aports/main/fp2-server"
pmbootstrap build fp2-server || { dump_pmbootstrap_log; exit 1; }
endgroup

group "install"
# --password is mandatory: omitting it drops into a getpass loop that never
# terminates without a TTY (pmb/commands/install.py:100-108), which would burn
# billable minutes until the job cap.
#
# It appears in this process's argv, which is acceptable on a single-tenant
# runner but would not be on a shared host. It does NOT reach pmbootstrap's own
# log: setup_login_chpasswd_user_from_arg writes it to a temp file inside the
# chroot, pipes it to chpasswd, and unlinks it before the image is copied
# (pmb/install/_install.py:232-251).
#
# --add fp2-server: this is now an appliance build, not just the bare base
# image iteration 1 produced. Confirmed flag (pmb/parse/arguments.py's
# `install` subcommand): "comma separated list of packages to be added to
# the rootfs".
install_log="$(mktemp)"
pmbootstrap install --password "$FP2_USER_PASSWORD" --add fp2-server 2>&1 | tee "$install_log" \
    || { dump_pmbootstrap_log; exit 1; }

# Cheap and immediate - catches the empty-secret trap (Decision 6) right here,
# rather than waiting for ci/verify-image.sh's loop-mount check further down.
# copy_ssh_keys() logs this exact line when ssh_keys=True but the glob matched
# no files (pmb/install/_install.py) - a real dispatch producing a green build
# with no way to log into it is exactly the brick this pipeline exists to
# prevent. Note this does NOT catch ssh_keys=False (that path returns before
# logging anything at all) - the fingerprint check in verify-image.sh is the
# assertion that covers both failure modes; this is only the earlier tripwire.
if grep -q "Public SSH keys not found" "$install_log"; then
    echo "ERROR: pmbootstrap logged 'Public SSH keys not found' during install." >&2
    echo "  The built image has no way to be logged into." >&2
    exit 1
fi
endgroup

group "image cleanup"
# Wi-Fi is no longer configured at build time at all: the image carries no
# Wi-Fi credential and the device gets one after flashing via
# `mise run wifi:set` (tasks/spec-wifi-post-flash.md). What stays here is the
# post-install cleanup that has to happen inside the image before export.

# Drop pmbootstrap's local package repo from the image's apk repositories.
# Real hardware showed `/mnt/pmbootstrap/packages/v26.06` as the first line
# of the flashed device's /etc/apk/repositories - a path that only exists
# inside the build chroot, so every on-device `apk update` errors on it.
# `pmbootstrap chroot --image` rewrites that file on entry (tasks/plan.md
# Decision 7), so this MUST stay the last --image invocation: a later one
# would put the line straight back. It used to sit after the (since removed)
# Wi-Fi substitution's --image calls; it's still unknown whether install
# itself leaves the line, so it stays unconditional, and ci/verify-image.sh
# asserts the final result either way.
pmbootstrap chroot --image --output stdout -- \
    sed -i '\|^/mnt/pmbootstrap/|d' /etc/apk/repositories \
    || { dump_pmbootstrap_log; exit 1; }

# `--image` mounts stay active after pmbootstrap exits - by design, so
# repeated invocations in one session skip repeated mount/unmount overhead
# (confirmed via pmb/chroot/shutdown.py: nothing unmounts a chroot except an
# explicit `pmbootstrap shutdown`). Left mounted, it collides with
# ci/verify-image.sh's own independent loop-mount of the same exported image
# a few steps later - hit exactly this for real (run 98201285506: "cannot
# mount /dev/loop1 read-only"). `shutdown` unmounts every chroot and detaches
# every loop-mounted image (pmb.install.losetup.detach_all()) - no
# confirmation prompt, nothing destructive, safe to run unconditionally here.
pmbootstrap shutdown
endgroup

group "export"
echo "--- disk after install ---"
df -h
pmbootstrap export "$export_folder"
echo "Exported to $export_folder"

# `-l`, not `-lL`: pmbootstrap export writes symlinks (not copies), and this is
# a listing, not a correctness check - it must not need to resolve them.
# Verified by running this for real: right after a build that completed both
# install and export cleanly (both logged DONE!), `ls -lL` still failed to stat
# several of these symlinks' targets - almost certainly `export` re-initialising
# the rootfs chroot for mkinitfs as a separate pmbootstrap invocation ("chroot
# not initialized! This is a bug!" appears in its own log), not a real problem
# with the export. Under `set -e` that turned a genuinely successful build into
# a reported script failure. Real target verification belongs in
# ci/verify-image.sh (Task 4), against the loop-mounted image, not here.
ls -l "$export_folder"
endgroup

group "verify"
bash ci/verify-image.sh "$export_folder" "$key_path"
endgroup

group "provenance"
# build-info.json describes what was actually built - it is provenance, not a
# reproducibility guarantee. pmaports is cloned at whatever the channel branch's
# HEAD was at build time, and Alpine mirror package versions float, so two
# builds from the same repo commit can still differ; this manifest is what
# makes that drift visible instead of invisible (tasks/plan.md Decision 4).
#
# --shallow-initial-clone (ci/pmbootstrap-init-answers.py) means the pmaports
# clone has no history beyond this commit - recording pmaports_commit works,
# but a future PMAPORTS_REV pin would need to drop that flag or explicitly
# fetch the target revision first. Noted here so it isn't rediscovered.
pmaports_commit="$(git -C "$aports" rev-parse HEAD)"
repo_commit="$(git rev-parse HEAD)"
built_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# sha256 per exported file, keyed by name relative to $export_folder. Computed
# from the resolved (symlink-following) target, over whatever is actually
# present - a known-dangling conditional export (see ci/verify-image.sh) simply
# has no entry here, which is itself an accurate description of the build.
sha_json="$(
    (cd "$export_folder" && find . -mindepth 1 -not -type d -exec sha256sum {} \; 2>/dev/null) \
        | awk '{hash=$1; $1=""; sub(/^[ \t]+/, ""); sub(/^\.\//, ""); print hash"\t"$0}' \
        | jq -Rn '[inputs | select(length > 0) | split("\t") | {(.[1]): .[0]}] | add // {}'
)"

jq -n \
    --arg pmbootstrap_version "$PMBOOTSTRAP_VERSION" \
    --arg pmbootstrap_commit "$actual_commit" \
    --arg pmaports_commit "$pmaports_commit" \
    --arg channel "$channel" \
    --arg device "$device" \
    --arg ui "$ui" \
    --arg repo_commit "$repo_commit" \
    --arg built_at "$built_at" \
    --argjson sha256 "$sha_json" \
    '{
        pmbootstrap_version: $pmbootstrap_version,
        pmbootstrap_commit: $pmbootstrap_commit,
        pmaports_commit: $pmaports_commit,
        channel: $channel,
        device: $device,
        ui: $ui,
        repo_commit: $repo_commit,
        built_at: $built_at,
        sha256: $sha256
    }' > "$export_folder/build-info.json"
echo "wrote $export_folder/build-info.json"
jq . "$export_folder/build-info.json"

# GITHUB_STEP_SUMMARY is Actions-only and unset elsewhere - this must still be
# a no-op standalone (Decision 5), so guard it rather than assume it exists.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    # -m, not -f: readlink -f returns non-zero (and under `set -e` silently
    # kills the script with no error message) if any part of the target chain
    # doesn't exist - found by hitting exactly that failure mode against a
    # different symlink in ci/verify-image.sh's exported-files check. By this
    # point verify has already confirmed fairphone-fp2.img resolves and is
    # non-empty, so this is defence in depth, not a live risk here.
    flashable_img="$(readlink -m "$export_folder/fairphone-fp2.img")"
    img_sha256="$(sha256sum "$flashable_img" | awk '{print $1}')"
    {
        echo "### fairphone-fp2 image"
        echo
        echo "\`fairphone-fp2.img\` SHA256: \`$img_sha256\`"
        echo
        echo "Check this against the downloaded file before flashing."
    } >> "$GITHUB_STEP_SUMMARY"
fi
endgroup
