#!/usr/bin/env bash
# Stage 2: non-interactive `init` - the experiment doc's "single most likely
# blocker". No CLI flag and no -y makes this work; see Unknown 2 in
# docs/experiments/01-pmbootstrap-in-ci.md for why.
#
# Run from anywhere: bash ci/stage2-init.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

source ci/lib/setup.sh
source ci/lib/init.sh

echo "Stage 2 passed."
