# Experiment 01 — Can `pmbootstrap` run non-interactively in GitHub Actions?

**Status:** not started
**Blocks:** everything in [`../ideas/fp2-appliance.md`](../ideas/fp2-appliance.md)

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

_To be filled in as stages complete. Record the pinned `pmbootstrap` version, the
exact working invocation, wall-clock time per stage, and peak disk usage._
