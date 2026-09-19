#!/usr/bin/env bash
# Stage 4: full image build and export. Artifact upload is left to the caller
# (GitHub Actions' upload-artifact, or just `cp -r` the export folder locally)
# since it isn't meaningful as a shell step on its own.
#
# Locally (Stage 0, on macOS via colima), the equivalent `install` command got
# through package installation and password-setting with zero prompts, then
# failed on a /dev/loop0p2 loop-device issue that looks specific to colima's
# nested virtualization - see Unknown 4/5 in docs/experiments/01-pmbootstrap-in-ci.md.
# Running this script on a real (non-nested) Linux host is specifically meant
# to reveal whether that failure follows or was Stage 0's own ceiling.
#
# Run from anywhere: bash ci/stage4-install.sh [export_folder]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export_folder="${1:-$PWD/export}"

source ci/lib/setup.sh
source ci/lib/init.sh

echo "--- enabling SSH key injection (throwaway key - a real build must use a real key, e.g. from a secret) ---"
mkdir -p "$HOME/.ssh"
ssh-keygen -t ed25519 -N "" -f "$HOME/.ssh/id_ed25519" -C "pmbootstrap-experiment" -q
pmbootstrap config ssh_keys True

echo "--- disk space before install ---"
df -h

pmbootstrap install --password "throwaway-experiment-pw"

echo "--- disk space after install (unknown 6) ---"
df -h

pmbootstrap export "$export_folder"
echo "Exported to $export_folder"
