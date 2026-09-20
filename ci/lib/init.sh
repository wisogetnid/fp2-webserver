# Runs the non-interactive init driver and verifies the result actually
# matches, not just that it exited 0 (see the qemu-amd64 near-miss recorded in
# docs/experiments/01-pmbootstrap-in-ci.md).
#
# DEVICE/UI/CHANNEL are exported so the driver and the assertions below read the
# same values - they used to be independent, which meant setting DEVICE changed
# only what was asserted, not what was built.
#
# Assumes ci/lib/setup.sh has already been sourced (pmbootstrap on PATH).
# Sourced, not executed: source ci/lib/init.sh
set -euo pipefail

: "${DEVICE:=fairphone-fp2}"
: "${UI:=none}"
# Not `edge`: that channel is rolling, so identical source would build a
# different image over time. See ci/pmbootstrap-init-answers.py.
: "${CHANNEL:=v26.06}"
export DEVICE UI CHANNEL

python3 "$(dirname "${BASH_SOURCE[0]}")/../pmbootstrap-init-answers.py"

device="$(pmbootstrap config device)"
ui="$(pmbootstrap config ui)"

# The channel is NOT a `pmbootstrap config` key - it is a property of the
# pmaports branch that `init` checked out, so read it from that branch's own
# pmaports.cfg. That is the source of truth rather than an echo of what we
# asked for: if the branch switch silently failed, this catches it.
aports="$(pmbootstrap config aports)"
channel="$(awk -F= '/^channel=/ {print $2; exit}' "$aports/pmaports.cfg")"

echo "device=$device ui=$ui channel=$channel"
[ "$device" = "$DEVICE" ]
[ "$ui" = "$UI" ]
[ "$channel" = "$CHANNEL" ]
