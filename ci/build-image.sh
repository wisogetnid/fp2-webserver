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
key_path="$HOME/.ssh/fp2_authorized.pub"

group() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::group::$*" || echo "--- $* ---"; }
endgroup() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::endgroup::" || true; }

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

# Written, not echoed. printf rather than echo, and never as a command argument.
umask 077
mkdir -p "$HOME/.ssh"
printf '%s\n' "$FP2_SSH_PUBKEY" > "$key_path"

# Validates the key and prints its fingerprint - safe to log, and it fails here
# on a malformed secret rather than after a two-minute build. Note the
# fingerprint line includes the key's comment, which is not masked by Actions:
# use a dedicated key with a neutral comment.
echo "SSH public key to be baked in:"
ssh-keygen -l -f "$key_path"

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
# init MUST run before the key is registered.
#
# If a key is already visible to pmbootstrap when the wizard runs, its SSH-keys
# confirm prompt starts firing, and the driver's generic handler answers with a
# blank line - accepting the default, which is config.ssh_keys, which is False
# on a first run. That yields a silently keyless image with exit 0: the same
# failure shape as the qemu-amd64 near-miss in Experiment 01. Do not move this.
# ---------------------------------------------------------------------------
group "init (device, ui, channel)"
source ci/lib/init.sh
endgroup

group "register ssh key"
# Point at this exact file. The default glob is ~/.ssh/*.pub, which would sweep
# in any other public key present on the host.
pmbootstrap config ssh_key_glob "$key_path"
pmbootstrap config ssh_keys True
echo "ssh_key_glob=$(pmbootstrap config ssh_key_glob) ssh_keys=$(pmbootstrap config ssh_keys)"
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
pmbootstrap install --password "$FP2_USER_PASSWORD"
endgroup

group "export"
echo "--- disk after install ---"
df -h
pmbootstrap export "$export_folder"
echo "Exported to $export_folder"
ls -lL "$export_folder"
endgroup
