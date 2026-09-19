#!/usr/bin/env bash
# Stage 1 (docs/experiments/01-pmbootstrap-in-ci.md): does pmbootstrap even
# install and run at all on a stock runner? No init, no install - just proves
# it installs and runs, and gives the real disk baseline for unknown 6.
#
# Run from anywhere: bash ci/stage1-smoke.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

source ci/lib/setup.sh

pmbootstrap --version

echo "--- disk space baseline (unknown 6) ---"
df -h

echo "--- binfmt_misc availability (informational) ---"
if [ -d /proc/sys/fs/binfmt_misc ]; then
    echo "binfmt_misc present"
    ls /proc/sys/fs/binfmt_misc || true
else
    echo "binfmt_misc NOT present - Stage 3 will likely need an explicit setup step"
fi
