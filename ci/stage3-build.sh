#!/usr/bin/env bash
# Stage 3: build a trivial armv7 package, isolated from any fp2-server
# APKBUILD correctness question. Uses main/hello-world, which postmarketOS
# itself maintains "to be built in the testsuite" - see
# docs/experiments/01-pmbootstrap-in-ci.md for why no custom aport is needed.
#
# Run from anywhere: bash ci/stage3-build.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

source ci/lib/setup.sh
source ci/lib/init.sh

# Stage 0 found pmbootstrap registers qemu binfmt itself - no extra setup step
# was needed in a --privileged container. If this fails here with a binfmt- or
# qemu-related error, register qemu-arm with binfmt_misc yourself first (e.g.
# `docker/setup-qemu-action` in CI, or the `qemu-user-static` package's own
# postinst locally) and re-run.

time pmbootstrap build --arch=armv7 --force hello-world
