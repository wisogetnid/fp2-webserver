# Experiment 01 — Can `pmbootstrap` run non-interactively in GitHub Actions?

**Status:** PASSED and **CLOSED** — all four stages succeeded for real on
GitHub Actions (run
[35466878642](https://github.com/wisogetnid/fp2-webserver/actions/runs/35466878642),
2026-09-19). Decision rule: **implement the MVP as written.**
**Blocks:** everything in [`../ideas/fp2-appliance.md`](../ideas/fp2-appliance.md)

**This experiment's own scripts (`ci/stage1-smoke.sh` … `ci/stage4-install.sh`,
`.github/workflows/pmbootstrap-experiment.yml`) have been retired.** The real
build pipeline promoted from their findings now lives in
[`ci/build-image.sh`](../../ci/build-image.sh) and
[`.github/workflows/build-image.yml`](../../.github/workflows/build-image.yml),
tracked as Iteration 1 in [`tasks/plan.md`](../../tasks/plan.md). This document
stays as the historical record of *how* that pipeline's design was arrived
at — the stage scripts it describes below no longer exist in the repo, and
should be read as "what proved the direction," not "what to run."

## Why this is first

The whole direction rests on a Linux CI runner owning the build. `pmbootstrap` does
not run natively on macOS, so if it cannot be driven non-interactively in GitHub
Actions there is no build host, and the one-pager needs rewriting rather than
implementing. Every other task in the MVP is ordinary work. This one is the bet.

Nothing else should be built until this is answered.

## Pass criteria

The experiment passes when a single `git push` triggers a workflow that, with **no
human input at any point**, produces a downloadable image artifact for
`fairphone-fp2`, and does so inside GitHub's job limits.

Partial passes are useful and are handled in the decision rule below.

## Known unknowns to resolve

These are the things that will decide the outcome. None of them are currently known,
and the flags below are **candidates to verify**, not established facts — confirm
each against `--help` for the exact `pmbootstrap` version pinned.

1. **Version and config format.** `pmbootstrap` changed its config handling between
   major versions (v2 used `~/.config/pmbootstrap.cfg`; v3 introduced a new file).
   Pin an exact version at the start and record it here — half the answers depend on
   which one is in use.
2. **Non-interactive `init`.** `pmbootstrap init` is a wizard. Determine whether it
   can be satisfied by committing a pre-written config file, by a global `-y`/`--yes`
   style flag, or by piping answers. This is the single most likely blocker.
3. **Non-interactive `install`.** `pmbootstrap install` normally prompts for user,
   password and SSH key handling. Find the flags that supply these (`--password` and
   an SSH-key option are the likely candidates) and confirm they cover every prompt.
4. **Privilege and namespaces.** `pmbootstrap` builds chroots and needs root or user
   namespaces. GitHub runners give passwordless `sudo`, so this is expected to work —
   confirm rather than assume.
5. **armv7 cross-build.** Needs `binfmt_misc` + `qemu-user-static` registered.
   Establish whether `pmbootstrap` sets this up itself or whether the workflow must
   do it first (e.g. via `docker/setup-qemu-action`).
6. **Disk space.** An `ubuntu-latest` runner has roughly 14 GB free. Chroots plus a
   rootfs image may approach that. If it does, the standard mitigation is deleting
   the preinstalled toolchains the runner ships with.
7. **Wall-clock and cost.** Emulated armv7 builds are slow, and a **private** repo
   bills Actions minutes against the free monthly allowance. Record the runtime — if
   a full build takes an hour, the cost of the CI direction is a real input to the
   decision, not a footnote.

## Staged plan

Each stage is cheap and fails informatively. Stop at the first failure and consult
the decision rule rather than pushing on.

### Stage 0 — Learn the flags locally, not in CI

Before writing any workflow, run `pmbootstrap` in a Linux container on the Mac
(Docker Desktop or Colima, likely `--privileged` given the chroot requirement).

The point is iteration speed: answering unknowns 1–3 takes many attempts, and doing
that through `git push` cycles wastes an afternoon. Get a working non-interactive
invocation locally first, then transcribe it into a workflow.

This stage has a second payoff — if it succeeds it is also the contingency plan
below, since a containerised build already solves the macOS problem without CI.

**Proves:** unknowns 1, 2, 3, and partially 4.

### Stage 1 — Runner smoke test

Minimal workflow on `ubuntu-latest`: install the pinned `pmbootstrap`, run
`pmbootstrap --version`, print available disk space.

**Proves:** it installs and runs at all; gives the real disk baseline for unknown 6.

### Stage 2 — Non-interactive `init`

Add the config approach found in Stage 0. The job must complete with the device set
to `fairphone-fp2`, UI set to `none`, and no prompt blocking.

**Proves:** unknown 2 — the most likely blocker. If this fails, go to the decision
rule; do not attempt Stage 3.

### Stage 3 — Build a trivial armv7 package

Build any small package — an aport with a single file is enough. Do **not** use the
real `fp2-server` package yet; a failure here should be unambiguously about the
toolchain, not about your `APKBUILD`.

**Proves:** unknowns 4 and 5, and gives a first read on build speed.

### Stage 4 — Full image build, export, and artifact upload

`pmbootstrap install` + `pmbootstrap export`, then upload the image with
`actions/upload-artifact`. Artifacts must be **private** — the image will contain the
Wi-Fi PSK.

**Proves:** unknowns 3, 6 and 7, and the pass criterion.

## Decision rule

| Outcome | Meaning | Action |
|---|---|---|
| All stages pass | The direction holds | Implement the MVP as written |
| Fails only at Stage 4 on disk or time limits | CI works, full image build doesn't fit | Split: CI builds and tests the package, a local container builds the image |
| Fails at Stage 2 | `pmbootstrap` cannot be driven non-interactively | Fall back to the containerised local build; drop CI from the one-pager |
| Fails at Stage 1 | `pmbootstrap` cannot run on a stock runner | Reconsider the whole approach before writing anything else |

## Contingency

If CI is not viable, reproducibility does not have to be abandoned — it moves into a
committed `Dockerfile` that pins the build environment. `docker run` on the Mac then
becomes the "one command," which still satisfies the project's actual success
criterion and still kills the snowflake. What is lost is the clean-runner guarantee
and the automatic build on push.

This is a demotion, not a defeat, and it is worth knowing early.

## Time box

Half a day. If Stage 2 is not passing by then, take the contingency rather than
continuing to fight the tooling — the goal is a reproducible build, and the
container route reaches it too.

## Results

### Pinned version

`pmbootstrap` **3.11.1** (tag `3.11.1`), cloned from
`https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git`.

**Correction:** this doc originally pinned 3.9.0, found by running
`git ls-remote --tags | tail -20` — the tail happened to land near, but not at,
the true end of an *unsorted* ref list, so several newer releases (3.10.0 through
3.11.1) were missed. Caught only because `pmaports`' current `pmaports.cfg`
declares `pmbootstrap_min_version=3.11.0` and 3.9.0 hit that check and refused to
run (see Unknown 2 below) — a good reminder that pmaports enforces this itself,
so a too-old pin fails loudly rather than silently. Correct way to list tags:
`git ls-remote --tags <url> | awk '{print $2}' | sed 's#refs/tags/##' | sort -V`.

Verified for this exact version by running `pmbootstrap --help`,
`pmbootstrap init --help`, `pmbootstrap install --help`, and
`pmbootstrap config --help` inside a plain `python:3.12-slim` container (no
privilege needed for `--help`). The `--help` output itself did not materially
differ from 3.9.0's for these four commands.

### Unknown 1 — version and config format: resolved

Confirmed directly from `pmbootstrap --help`'s `-c CONFIG` option: the config file
is `pmbootstrap_v3.cfg` (default location `~/.config/`), matching the "v3
introduced a new file" note above. Global flag is `-c`/`--config`, not a
version-specific env var.

### Unknown 2 — non-interactive `init`: **confirmed blocker, with a concrete fix path**

This is the most important finding, and it needed reading `pmb/config/init.py`
and `pmb/helpers/cli.py` in the pmbootstrap source directly (the `init` wizard
logic is unchanged between 3.9.0, where this was first read, and the 3.11.1
version actually pinned below) — nothing here is inferred from search results.

**`init` has no CLI flags for values.** `pmbootstrap init --help` shows only
`--shallow-initial-clone`. No config-injection flag, no device/UI flag.

**`pmbootstrap config <key> <value>` cannot bootstrap a config from nothing.**
Tested directly: running `pmbootstrap config work ...` before any `init` fails
with `ERROR: Run 'pmbootstrap init' first to generate a config file`. `config` can
only edit a `pmbootstrap_v3.cfg` that already exists — it is not a way to skip the
wizard, only a way to tweak it afterwards.

**`-y`/`--assume-yes` does not do what it sounds like, and makes this *harder*,
not easier.** Read directly from `pmb/helpers/cli.py`: `confirm()` checks
`if get_context().assume_yes: return True` — unconditionally `True`, not "accept
the displayed default." Two consequences:
- Every yes/no prompt in the wizard (e.g. "Change them?" for additional options,
  "Change mirror?") gets auto-answered **yes**, which *opens* optional sub-flows
  (extra space / boot size / jobs / ccache / sudo timer / mirror selection —
  including a live HTTP call to `postmarketos.org/mirrors.json`) that a plain
  blank-default answer would have skipped entirely.
- The old CI folklore (`yes "" | pmbootstrap init`, found in search results) is
  answering a **different** kind of prompt — the free-text/choice prompts built
  on `ask()`, not `confirm()`. Those are unaffected by `-y` and still read from
  stdin regardless.

**The wizard's prompt sequence is conditional, not fixed-length.** Traced through
`pmb/config/init.py`'s `frontend()` line by line. Confirmed prompts, in order:
work path → pmaports path (triggers a real `pmaports` clone) → channel → vendor →
device codename → kernel → **[conditional]** provider selects (only if the
device's `APKBUILD` declares `_pmb_select` — unknown for `fairphone-fp2` without
running it) → **[conditional]** keymap (only if the device exists and has
keymaps) → username → **[conditional]** 3× provider-select for
`postmarketos-base`/`-base-ui`/`-usb-moded` → UI → **[conditional]** UI extras →
systemd choice → **[conditional]** UI provider select → additional-options
confirm → extra packages → timezone confirm (**skipped entirely** if the
container has no `/etc/localtime`, which ours didn't) → locale → hostname → SSH
keys confirm (**skipped entirely and auto-`False`** if no keys match
`ssh_key_glob` — relevant, since `--password`-style secrets aside, the FP2 image
needs a baked SSH key per the MVP doc) → build-packages confirm → optional
zap-chroots confirm (skipped on a fresh work dir).

Because several steps are conditional on runtime data (does this device have
multiple kernel/keymap options, does this package declare `_pmb_select`), a
blind fixed sequence of piped answers is fragile: one wrong guess about whether
a conditional prompt fires shifts every subsequent answer onto the wrong
question. This — not a single infinite-loop bug — is almost certainly what
produced the exact-same-question-repeating, 64MB-of-output behavior seen in an
earlier `yes "" | pmbootstrap -y init` attempt: a slow `pmaports` clone plus a
non-fixed prompt sequence being blindly fed a single repeated answer.

**Conclusion — resolved.** Built the fix: a `pexpect`-based driver,
[`ci/pmbootstrap-init-answers.py`](../../ci/pmbootstrap-init-answers.py), that
matches on each prompt's literal text (not position) and sends the right answer
for that prompt, accepting pmbootstrap's own default for everything else.

**Verified working end-to-end** in the container defined by
[`Dockerfile.pmbootstrap-dev`](../../Dockerfile.pmbootstrap-dev) (pmbootstrap
3.11.1, non-root user, passwordless sudo — matching a GitHub Actions runner):

```
$ python3 ci/pmbootstrap-init-answers.py
...
[92mDONE![0m
--- pmbootstrap init exited with status 0 ---
$ pmbootstrap config device
fairphone-fp2
$ pmbootstrap config ui
none
```

One real bug found and fixed along the way, worth recording because it's a
non-obvious failure mode: the driver's first version used the regex
`Vendor:\s*$` for the vendor prompt, which never matched, because pmbootstrap
always shows a bracketed default — even on a first-ever `init` it defaults to
its own built-in fallback device, `qemu-amd64` (prompt text is literally
`Vendor [qemu]: `, not `Vendor: `). The unmatched pattern silently fell through
to the generic "accept blank" handler, so the first full run "succeeded" with
exit 0 but silently configured `qemu-amd64` instead of `fairphone-fp2` — a
successful-looking non-interactive `init` for the *wrong device*, which would
have been easy to miss without checking `pmbootstrap config device` afterward.
Fixed by requiring `.*` before the colon in every specific pattern
(`Vendor.*:\s*$`). **Lesson for later stages: always verify `pmbootstrap config`
values after any non-interactive `init`, don't just check the exit code.**

fp2 also turned out to be in pmaports' "Testing" device category (not
"Main"/"Community"), and has exactly one kernel option and no keymap choices for
this device, so those two wizard steps didn't even fire — one more instance of
the prompt sequence being genuinely conditional, as suspected above.

### Unknown 3 — non-interactive `install`: **resolved, no prompts at all**

Ran `pmbootstrap install --password "throwaway-test-pw"` directly (no `pexpect`
driver needed) against the `fairphone-fp2` / `ui=none` config from Unknown 2,
after enabling SSH key injection (`pmbootstrap config ssh_keys True` with a
throwaway `~/.ssh/id_ed25519.pub` present, matching the MVP's "baked SSH key"
requirement). **It never blocked on stdin at all** — `--password` covers the
account-creation prompt exactly as its `--help` text promised, and SSH keys are
supplied entirely through the `config` values set at `init` time, not through an
`install` flag. This is a much simpler interactivity story than `init`: no
`pexpect` driver is needed for `install`, just the right flags plus a config
that's already correct.

It proceeded through, in order and unattended: native chroot prep, armv7 rootfs
chroot creation, **automatic qemu binfmt registration** ("Register qemu binfmt
(arm)" — pmbootstrap did this itself, no `docker/setup-qemu-action`-equivalent
step needed on this container), package installation
(`postmarketos-base device-fairphone-fp2 postmarketos-base-nofde sudo-rs`),
`mkinitfs`, and non-interactively setting the login password for `user` — before
hitting an unrelated failure (below).

### Unknown 4 (privilege/namespaces) and Unknown 5 (armv7/binfmt): resolved

Chroot creation, `sudo`, and **qemu binfmt registration all worked automatically**
with no manual setup beyond the packages listed in `Dockerfile.pmbootstrap-dev`/
`ci/lib/setup.sh` — pmbootstrap handles the `qemu-user-static`/`binfmt_misc`
registration itself ("Register qemu binfmt (arm)" in the logs), it does not need
to be pre-armed by the workflow. Confirmed on the real runner in the second run
below: the commented-out `docker/setup-qemu-action` step was never needed.

The `/dev/loop0p2` device-node failure seen locally in Stage 0 (a container
under colima's nested virtualization on macOS refused `mknod` even under
`--privileged`) was correctly diagnosed as **Stage 0's own ceiling, not a
pmbootstrap-in-CI issue** — the real run below shows `pmbootstrap install`
completing all four of its own install phases, including disk-image
partitioning, with zero errors on a stock `ubuntu-latest` runner.

### Unknown 6 (disk) and 7 (wall-clock/cost): resolved, and better than expected

See the real run below: peak-ish disk usage stayed at **~13G free out of 72G**
(barely moved from the 14G baseline — the full `fairphone-fp2` install and
export used well under 1GB), and the entire four-stage pipeline (four separate
runner VMs, each redoing full setup from scratch) took **under 5 minutes of
wall-clock time in total**. The doc's worry about disk exhaustion and an
hour-long build did not materialize, at least for this device/UI combination.

### Stages 1–4: scripted, then run twice for real on GitHub Actions

Rather than write the stage logic straight into the workflow YAML, it's
factored into standalone shell scripts that the workflow merely calls:

- `ci/lib/setup.sh` — installs pmbootstrap's system dependencies and the pinned
  pmbootstrap (kept in sync with `Dockerfile.pmbootstrap-dev`'s package list)
- `ci/lib/init.sh` — runs `ci/pmbootstrap-init-answers.py` and verifies the
  resulting `pmbootstrap config` values, not just the exit code
- `ci/stage1-smoke.sh`, `ci/stage2-init.sh`, `ci/stage3-build.sh`,
  `ci/stage4-install.sh` — one per stage, each runnable standalone

**These scripts run on any real Debian/Ubuntu Linux host, not just inside
GitHub Actions.** `ci/stage2-init.sh` was actually re-verified end-to-end this
way, in a fresh throwaway container with nothing pre-installed (not the Stage 0
dev container), and it reached `device=fairphone-fp2 ui=none` again. If a real
(non-nested-virtualization) Linux machine becomes available before a GitHub
remote does, these scripts can answer Stages 3 and 4 directly — `bash
ci/stage3-build.sh`, `bash ci/stage4-install.sh` — with no CI or remote
required. What a real Linux host *can't* substitute for is confirming behavior
specific to the `ubuntu-latest` runner image itself (exact kernel, exact
preinstalled packages) — that part still needs the workflow.

[`.github/workflows/pmbootstrap-experiment.yml`](../../.github/workflows/pmbootstrap-experiment.yml)
(`workflow_dispatch`-only, so it won't fire on push once this repo gets a
remote) chains the same four scripts as jobs (`stage1-smoke` → `stage2-init` →
`stage3-build` → `stage4-full-install`, via `needs:`), using exactly the
commands verified locally in Stage 0 above: the same system package list,
`main/hello-world` for the Stage 3 armv7 build, and
`pmbootstrap install --password ...` with a throwaway SSH key for Stage 4.

Two things it's specifically designed to surface, called out in comments in the
file itself:
- Whether `pmbootstrap`'s automatic qemu-binfmt registration (which needed no
  extra setup step locally) also needs nothing extra on a stock `ubuntu-latest`
  kernel — a commented-out `docker/setup-qemu-action` step is left in place to
  uncomment if Stage 3 fails on this specifically.
- Whether Stage 4 hits the same `/dev/loop0p2` failure Stage 0 did locally. If
  it does, that upgrades this from "probably a colima artifact" to "a real
  pmbootstrap-in-CI blocker" and changes the decision-rule outcome; if it
  doesn't, it confirms the local failure was Stage 0's own ceiling as suspected.

### First real run (run 96041526819): Stage 1 passed, Stage 2 failed on a bug in our own script — not on pmbootstrap

**Stage 1 passed outright**, and gave real data:
- `pmbootstrap --version` printed `3.11.1` — matches the pin exactly.
- Disk baseline: **14G available of 72G total (82% used)** on a stock
  `ubuntu-latest` runner before any pmbootstrap activity — matches the
  original doc's estimate ("roughly 14 GB free") almost exactly.
- `binfmt_misc` is present but with no `arm`/`qemu` handler pre-registered
  (only `llvm-*` and `python3.12` entries) — consistent with Stage 0's finding
  that pmbootstrap registers qemu binfmt itself; Stage 3 is the real test of
  whether that self-registration also works here.

**Stage 2 failed**, but the failure is a bug in `ci/pmbootstrap-init-answers.py`,
not a finding about pmbootstrap:

```
FileNotFoundError: [Errno 2] No such file or directory: '/home/builder'
```

The driver hardcoded `cwd="/home/builder"` for `pexpect.spawn(...)`, copied
from Stage 0's local container where the user was named `builder`. GitHub's
`ubuntu-latest` runner uses a user named `runner` (home `/home/runner`), so the
`chdir` failed before pmbootstrap even started — the wizard itself was never
exercised on the real runner. **This is exactly the kind of environment-coupling
bug that local container testing can hide**: the local Stage 0 checks
(including the later re-verification "in a fresh throwaway container") all
happened to reuse the same `builder` username, so the hardcoded path never got
exercised against a different one until the real runner did.

Fixed: `cwd=os.path.expanduser("~")` instead of a hardcoded path. Re-verified
locally by reproducing the exact failure condition — a fresh container with a
user literally named `runner` — and `ci/stage2-init.sh` passed there too
(`device=fairphone-fp2 ui=none`, exit 0), before re-dispatching for real (next
section).

This never put Unknown 2's resolution in doubt (the wizard-answering approach
was already verified correct from Stage 0's original run); it only meant Stage
2's real-CI confirmation was still pending a re-run with the fix.

### Second real run (35466878642): all four stages passed — experiment PASSED

With the `cwd` fix pushed, all four stages passed in one run:
[35466878642](https://github.com/wisogetnid/fp2-webserver/actions/runs/35466878642).
This is the doc's pass criterion, met for real: a workflow, triggered with no
human input at any point, produced a downloadable `fairphone-fp2` image
artifact, well inside GitHub's job limits.

**Stage 2** (`init`) completed exactly as it did locally: `device=fairphone-fp2
ui=none`, exit 0.

**Stage 3** (`hello-world` armv7 build) succeeded in **51 seconds**, using real
cross-compilation (`crossdirect`/`gcc-armv7`) after pmbootstrap registered qemu
binfmt itself — `Register qemu binfmt (arm)` in the log, no
`docker/setup-qemu-action`-equivalent step needed. (Locally, the same build took
~29s in colima; the real-runner number is the one that matters, and it's still
well under a minute.)

**Stage 4** (`install` + `export` + artifact upload) is the big result: the
`/dev/loop0p2` failure from Stage 0 **did not occur**. `pmbootstrap install`
completed all four of its own phases — PREPARE NATIVE CHROOT, CREATE DEVICE
ROOTFS, PREPARE INSTALL BLOCKDEVICE, FILL INSTALL BLOCKDEVICE — with zero
errors, then `pmbootstrap export` produced `fairphone-fp2.img` (plus
`boot.img`, `dtbo.img`, the Android-recovery-flashable zip, and the rest of the
usual export set), and `actions/upload-artifact` uploaded a 204MB
`fairphone-fp2-experiment-image` artifact
(SHA256 `a918940a2b1d495f2341df61670264f071b718cd0abb63abd3366d8e70ce81cc`).
This confirms the Stage 0 loop-device failure really was specific to colima's
nested virtualization on macOS, exactly as suspected — it is not a
pmbootstrap-in-CI issue.

**Unknowns 6 and 7, with real numbers:**
- Disk: 14G free at baseline (Stage 1) → 13G free after the full install (Stage
  4) — the entire `fairphone-fp2` build, across all four independently-set-up
  jobs, used under 1GB of additional disk. No exhaustion risk found.
- Wall-clock: Stage 1 ~20s, Stage 2 ~25s, Stage 3 ~78s, Stage 4 ~131s (install +
  export + upload) — **under 5 minutes of total wall-clock time**, each stage
  in its own fresh runner VM redoing full setup from scratch. Billable Actions
  minutes across all four jobs: roughly 7 minutes, rounding each job up to the
  next whole minute. Nowhere near the doc's "if a full build takes an hour"
  concern.
- Artifact privacy: an unauthenticated request to the GitHub API for this repo
  returned 404 (consistent with a private repository — GitHub returns 404
  rather than 403 for private repos to keep their existence from leaking to
  unauthorized requests). This was flagged here as needing direct confirmation
  before any real secret went near the workflow, since "private repo" was only
  inferred from an indirect signal.

  **Rewritten, not deleted, once Iteration 1 actually shipped:** rather than
  chase that confirmation, the real pipeline sidesteps the question for the
  base image specifically. It bakes no recoverable secret into the image at
  all — root locked, a high-entropy user password from a repository secret,
  no build-time SSH host keys (see `tasks/plan.md` Decision 2, and
  `ci/verify-image.sh`, which asserts this on every build rather than assuming
  it) — so artifact visibility stops being load-bearing for *this* artifact.
  Artifacts are still kept private as defence in depth, and this does **not**
  extend to the Wi-Fi PSK: that is a genuinely sensitive value the one-pager
  defers to iteration 2, and confirming the repo's actual visibility setting
  directly is still a real prerequisite before that PSK goes anywhere near a
  workflow.

## Outcome and decision

**All stages passed.** Per the Decision Rule table above: **the direction
holds — implement the MVP as written.**

Everything tested here used throwaway values (`throwaway-experiment-pw`, a
freshly generated SSH keypair) specifically so a public artifact during
experimentation would cost nothing. Iteration 1 (`tasks/plan.md`) picked this
up and replaced the throwaway identity with a real one from repository
secrets — see the rewritten note above for how it also closed the
artifact-privacy question for the base image, and what it deliberately did
not close (the Wi-Fi PSK, still pending for iteration 2).
