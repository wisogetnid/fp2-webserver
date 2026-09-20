#!/usr/bin/env python3
"""Drive `pmbootstrap init` non-interactively.

Written for Experiment 01 (docs/experiments/01-pmbootstrap-in-ci.md): pmbootstrap
3.11.1's `init` wizard has no CLI flags for its values, `-y`/`--assume-yes` only
auto-confirms yes/no prompts (and can open *more* of them, e.g. the mirror
sub-flow), and the prompt sequence itself is conditional on device/package
metadata rather than fixed-length. Piping a fixed list of blank/`yes ""` answers
is therefore fragile: one wrong guess about whether a conditional prompt fires
shifts every later answer onto the wrong question.

This drives the wizard by matching each prompt's literal text instead of by
position, and accepts pmbootstrap's own default for everything except the
values this project needs to pin.

Values come from the environment. `ci/lib/init.sh` is the normal entry point and
sets them; the defaults below match its own so the script still runs standalone.
Whichever sets them, `ci/lib/init.sh` asserts the resulting `pmbootstrap config`
afterwards, so a disagreement fails loudly rather than producing a wrong image.
"""

import os
import sys

import pexpect

# DEVICE is split on the first "-" into the vendor and codename the wizard asks
# for separately (e.g. "fairphone-fp2" -> "fairphone" + "fp2"). Codenames may
# themselves contain dashes, so only the first one separates.
DEVICE = os.environ.get("DEVICE") or "fairphone-fp2"
DEVICE_VENDOR, _, DEVICE_CODENAME = DEVICE.partition("-")

UI = os.environ.get("UI") or "none"

# Pin a release channel. The wizard defaults to `edge`, which is rolling - two
# builds a week apart would then produce different images from identical source,
# which is the opposite of what this pipeline exists to provide. pmbootstrap
# fetches the branch itself if the initial clone was shallow (see
# switch_to_channel_branch in pmb/config/pmaports.py), so --shallow-initial-clone
# below stays compatible with this.
CHANNEL = os.environ.get("CHANNEL") or "v26.06"

if not DEVICE_VENDOR or not DEVICE_CODENAME:
    sys.exit(f"DEVICE must look like '<vendor>-<codename>', got {DEVICE!r}")

# (prompt regex, answer to send) - checked in order, first match wins.
SPECIFIC_ANSWERS = [
    # pmbootstrap shows its built-in fallback device (qemu-amd64) as the
    # bracketed default even on a first-ever init, so these need `.*` before
    # the colon - a bare "Vendor:\s*$"/"Device codename:\s*$" never matches
    # and silently falls through to the generic handler (i.e. accepts qemu).
    (r"Channel.*:\s*$", CHANNEL),
    (r"Vendor.*:\s*$", DEVICE_VENDOR),
    (r"Device codename.*:\s*$", DEVICE_CODENAME),
    (r"User interface.*:\s*$", UI),
]

GENERIC_PROMPT = r":\s*$"  # every pmbootstrap ask()/confirm() prompt ends this way
TRACEBACK = r"Traceback \(most recent"
MAX_PROMPTS = 200  # safety net against a genuine infinite loop, not expected to be hit


def main() -> int:
    print(
        f"--- driving pmbootstrap init: device={DEVICE} "
        f"(vendor={DEVICE_VENDOR} codename={DEVICE_CODENAME}) "
        f"ui={UI} channel={CHANNEL} ---"
    )

    child = pexpect.spawn(
        "pmbootstrap",
        ["init", "--shallow-initial-clone"],
        encoding="utf-8",
        timeout=900,  # the pmaports clone step can be slow
        cwd=os.path.expanduser("~"),
    )
    child.logfile_read = sys.stdout

    patterns = [p for p, _ in SPECIFIC_ANSWERS] + [TRACEBACK, GENERIC_PROMPT, pexpect.EOF]
    n_specific = len(SPECIFIC_ANSWERS)
    traceback_idx = n_specific
    generic_idx = n_specific + 1
    eof_idx = n_specific + 2

    for _ in range(MAX_PROMPTS):
        idx = child.expect(patterns)
        if idx < n_specific:
            child.sendline(SPECIFIC_ANSWERS[idx][1])
        elif idx == traceback_idx:
            child.expect(pexpect.EOF, timeout=10)
            print("\n--- pmbootstrap raised a Python exception, see traceback above ---")
            return 1
        elif idx == generic_idx:
            child.sendline("")
        elif idx == eof_idx:
            break
    else:
        print(f"\n--- gave up after {MAX_PROMPTS} prompts without reaching EOF ---")
        return 1

    child.close()
    status = child.exitstatus
    print(f"\n--- pmbootstrap init exited with status {status} ---")
    return status if status is not None else 1


if __name__ == "__main__":
    raise SystemExit(main())
