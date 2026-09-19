#!/usr/bin/env python3
"""Drive `pmbootstrap init` non-interactively.

Written for Experiment 01 (docs/experiments/01-pmbootstrap-in-ci.md): pmbootstrap
3.9.0's `init` wizard has no CLI flags for its values, `-y`/`--assume-yes` only
auto-confirms yes/no prompts (and can open *more* of them, e.g. the mirror
sub-flow), and the prompt sequence itself is conditional on device/package
metadata rather than fixed-length. Piping a fixed list of blank/`yes ""` answers
is therefore fragile: one wrong guess about whether a conditional prompt fires
shifts every later answer onto the wrong question.

This drives the wizard by matching each prompt's literal text instead of by
position, and accepts pmbootstrap's own default for everything except the
values this project needs to pin.
"""

import os
import sys

import pexpect

DEVICE_VENDOR = "fairphone"
DEVICE_CODENAME = "fp2"
UI = "none"

# (prompt regex, answer to send) - checked in order, first match wins.
SPECIFIC_ANSWERS = [
    # pmbootstrap shows its built-in fallback device (qemu-amd64) as the
    # bracketed default even on a first-ever init, so these need `.*` before
    # the colon - a bare "Vendor:\s*$"/"Device codename:\s*$" never matches
    # and silently falls through to the generic handler (i.e. accepts qemu).
    (r"Vendor.*:\s*$", DEVICE_VENDOR),
    (r"Device codename.*:\s*$", DEVICE_CODENAME),
    (r"User interface.*:\s*$", UI),
]

GENERIC_PROMPT = r":\s*$"  # every pmbootstrap ask()/confirm() prompt ends this way
TRACEBACK = r"Traceback \(most recent"
MAX_PROMPTS = 200  # safety net against a genuine infinite loop, not expected to be hit


def main() -> int:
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
