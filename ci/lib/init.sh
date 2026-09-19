# Runs the non-interactive init driver and verifies the result actually
# matches, not just that it exited 0 (see the qemu-amd64 near-miss recorded in
# docs/experiments/01-pmbootstrap-in-ci.md).
#
# Assumes ci/lib/setup.sh has already been sourced (pmbootstrap on PATH).
# Sourced, not executed: source ci/lib/init.sh
set -euo pipefail

: "${DEVICE:=fairphone-fp2}"
: "${UI:=none}"

python3 "$(dirname "${BASH_SOURCE[0]}")/../pmbootstrap-init-answers.py"

device="$(pmbootstrap config device)"
ui="$(pmbootstrap config ui)"
echo "device=$device ui=$ui"
[ "$device" = "$DEVICE" ]
[ "$ui" = "$UI" ]
