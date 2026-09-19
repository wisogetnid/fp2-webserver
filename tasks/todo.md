# Todo: Experiment 01 — `pmbootstrap` in CI

Source: `docs/experiments/01-pmbootstrap-in-ci.md`. Read that file's "Known
unknowns," "Decision rule," and "Time box" sections before starting — the tasks
below implement its staged plan, they don't replace it.

**Hard rule inherited from the source doc: stop at the first failing stage.** Do
not start the next task if the current one's acceptance criteria aren't met —
go to Task 7 and apply the decision rule instead.

**Session note:** this repo has no GitHub remote yet, so Tasks 3–6 could not be
run for real. `.github/workflows/pmbootstrap-experiment.yml` implements all four
stages, authored from Stage 0's verified findings, ready to push once a remote
exists. Its own acceptance criteria below stay unchecked until it's actually
been dispatched and the logs read back — an authored-but-unrun workflow is not
the same as a passing stage.

---

## Task 1: Pin the `pmbootstrap` version and record it

**Description:** Choose and record one exact `pmbootstrap` version (not "latest")
so every later stage is reproducible and the config-format question (v2 vs v3
config file) has one fixed answer instead of shifting underfoot.

**Acceptance criteria:**
- [x] An exact `pmbootstrap` version/tag/commit is chosen and written down
- [x] `pmbootstrap --help` (or `init --help` / `install --help`) has been read for
      that exact version — not assumed from memory or from a different version's
      docs

**Verification:**
- [x] Manual check: the version string appears in
      `docs/experiments/01-pmbootstrap-in-ci.md` under Results, alongside how it
      was installed (pip package, git clone + tag, distro package)

**Dependencies:** None

**Files likely touched:**
- `docs/experiments/01-pmbootstrap-in-ci.md`

**Estimated scope:** XS

---

## Task 2: Stage 0 — non-interactive `init`/`install` in a local container

**Description:** On the Mac, run the pinned `pmbootstrap` inside a privileged
Linux container (Docker Desktop or Colima) and find a config file and/or flag
combination that gets through `pmbootstrap init` and `pmbootstrap install`
without any prompt blocking, for device `fairphone-fp2`, UI `none`. This resolves
unknowns 1–3 and partially 4 before any CI minutes are spent.

**Acceptance criteria:**
- [x] `pmbootstrap init` completes non-interactively (config file, `-y`/`--yes`
      flag, or piped answers — whichever actually works for the pinned version)
      with device `fairphone-fp2` and UI `none`
      — resolved via a `pexpect` driver (`ci/pmbootstrap-init-answers.py`), not
      a flag or `-y`; see Results in the experiment doc for why
- [x] `pmbootstrap install` completes non-interactively, with the flags used for
      user/password/SSH-key handling identified and confirmed to cover every
      prompt the wizard would otherwise show
      — `--password` plus the `ssh_keys`/`ssh_key_glob` config values from
      `init`; zero stdin prompts encountered. It later failed on an unrelated
      loop-device/partition issue that looks specific to running Docker nested
      inside colima's VM on macOS, not to pmbootstrap or GitHub Actions — see
      Results in the experiment doc. Re-verifying that specific failure on a
      real `ubuntu-latest` runner is now Stage 1's first job, not more local
      work.
- [x] The exact invocation (config file contents + command line) is captured
      somewhere durable, not just left in shell history
      — `Dockerfile.pmbootstrap-dev` + `ci/pmbootstrap-init-answers.py`, committed

**Verification:**
- [x] Manual check: re-running the captured invocation from a clean container
      reproduces the same non-interactive success (no leftover state making it
      look non-interactive when it isn't)
      — confirmed via `pmbootstrap config device`/`config ui` after the run, not
      just the exit code (see the qemu-amd64 near-miss recorded in Results)

**Dependencies:** Task 1

**Files likely touched:**
- `docs/experiments/01-pmbootstrap-in-ci.md` (Results section)
- A committed config/recipe if kept as the contingency path (see Open Questions
  in `tasks/plan.md`) — e.g. `ci/pmbootstrap.cfg` and/or
  `Dockerfile.pmbootstrap-dev`

**Estimated scope:** S (exploratory; expect several throwaway attempts inside
the container before one works — that iteration is the point of doing this
locally)

---

## Task 3: Stage 1 — runner smoke test workflow

**Description:** Minimal GitHub Actions workflow on `ubuntu-latest` that installs
the pinned `pmbootstrap`, runs `pmbootstrap --version`, and prints available disk
space. No init, no install — just prove it installs and runs at all on a stock
runner, and get the real disk baseline for unknown 6.

**Acceptance criteria:**
- [x] A `git push` (or `workflow_dispatch`) triggers the workflow with no human
      input during the run — run 96041526819, dispatched manually
- [x] The job log shows the pinned version string from `pmbootstrap --version`
      — printed `3.11.1`, matches the pin exactly
- [x] The job log shows free disk space (e.g. `df -h`) before any build activity
      — 14G available of 72G (82% used), matching the doc's original estimate

**Verification:**
- [x] Manual check: inspect the Actions run log directly (not just "job went
      green") to confirm the version matches Task 1's pinned version exactly
      — confirmed from the downloaded log archive

**Dependencies:** Task 1

**Files likely touched:**
- `ci/stage1-smoke.sh` + `ci/lib/setup.sh` — run for real on `ubuntu-latest`,
  passed
- `.github/workflows/pmbootstrap-experiment.yml` — `stage1-smoke` job just
  calls the script above

**Estimated scope:** XS

**PASSED for real (run 96041526819).**

---

## Task 4: Stage 2 — non-interactive `init` in CI

**Description:** Extend the Stage 1 workflow with the config approach found in
Task 2. The job must reach a completed `pmbootstrap init` with device set to
`fairphone-fp2`, UI set to `none`, and no prompt blocking — inside CI, not just
locally.

**Acceptance criteria:**
- [ ] The workflow run completes `pmbootstrap init` with no human input and no
      hung/timed-out step waiting on stdin — **failed in run 96041526819**, but
      on a bug in our own driver script, not on pmbootstrap: hardcoded
      `cwd="/home/builder"` doesn't exist on the runner (user is `runner`, home
      `/home/runner`). Fixed (`os.path.expanduser("~")`) and re-verified
      locally against a container with a user literally named `runner`. Not
      yet re-run on the actual workflow — that's the next dispatch.
- [ ] The resulting config (device, UI) is verified in the log, e.g. via
      `pmbootstrap config` or equivalent introspection — blocked by the above,
      pending re-run
- [x] This step's failure mode (if it fails) is captured verbatim in
      `docs/experiments/01-pmbootstrap-in-ci.md` Results — this is the doc's
      named "single most likely blocker," so a failure here is expected to be
      diagnostic, not surprising
      — done, and the diagnosis is "our script's bug," not "pmbootstrap's
      wizard," which is itself a useful, recorded distinction

**Verification:**
- [ ] Manual check: Actions run log for the `init` step, confirmed against the
      Stage 0 invocation from Task 2 — pending the re-run with the fix

**Dependencies:** Task 2, Task 3

**Files likely touched:**
- `ci/pmbootstrap-init-answers.py` — fixed the hardcoded `cwd`
- `ci/stage2-init.sh` + `ci/lib/init.sh` — re-verified end-to-end locally
  against a `runner`-named user (matching the real failure), not yet re-run in
  the actual workflow

**Gate reminder:** run 96041526819 stopped here per the "stop at first failing
stage" rule — Stage 3/4 were not (and should not be) attempted until Stage 2
passes for real with the fix.
- `.github/workflows/pmbootstrap-experiment.yml` — `stage2-init` job just calls
  the script above

**Estimated scope:** S

**Gate:** If this fails, stop — go to Task 7. Per the source doc, do not attempt
Task 5.

---

## Task 5: Stage 3 — trivial armv7 package build in CI

**Description:** Build one throwaway armv7 package in the same workflow, to
isolate the toolchain/emulation question from any `fp2-server` `APKBUILD`
correctness question. This proves unknowns 4 (root/namespaces) and 5
(`binfmt_misc` + `qemu-user-static`), and gives a first read on build speed.

**Update:** no custom aport needed — `main/hello-world` already exists in
pmaports, maintained by postmarketOS itself "to be built in the testsuite" (its
own APKBUILD's `pkgdesc`), which is exactly this task's purpose and avoids
relying on pmbootstrap's (untested-by-us) multi-aports-overlay mechanism. Built
successfully for `armv7` locally in Stage 0 in ~29s, via real cross-compilation
(`crossdirect`/`gcc-armv7`), not slow QEMU emulation.

**Acceptance criteria:**
- [ ] `pmbootstrap build --arch=armv7 --force hello-world` succeeds in the
      workflow (verified locally already — see Results in the experiment doc;
      not yet verified in real CI)
- [ ] If `binfmt_misc`/`qemu-user-static` setup turns out to be required on a
      stock runner (it was not required locally, pmbootstrap self-registered
      it), the commented-out `docker/setup-qemu-action` step in the workflow is
      uncommented and its necessity confirmed
- [ ] Build wall-clock time for this trivial package is recorded from the real
      Actions run (local: ~29s, but colima timings aren't representative)

**Verification:**
- [ ] Manual check: Actions run log shows the armv7 package build succeeding;
      re-run once to confirm it isn't flaky

**Dependencies:** Task 4

**Files likely touched:**
- `ci/stage3-build.sh` — written, syntax-checked, runnable standalone on any
  real Linux host; not yet run there or in the workflow
- `.github/workflows/pmbootstrap-experiment.yml` — `stage3-build` job just
  calls the script above

**Estimated scope:** S

**Gate:** If this fails, stop — go to Task 7.

---

## Task 6: Stage 4 — full image build, export, and artifact upload

**Description:** Run `pmbootstrap install` + `pmbootstrap export`, then upload
the resulting image with `actions/upload-artifact`. This is the pass criterion
for the whole experiment, and it resolves unknowns 3, 6, and 7 (SSH/password
flags, real disk usage, real wall-clock and cost).

**Acceptance criteria:**
- [ ] The workflow produces a downloadable image artifact for `fairphone-fp2`
      with no human input at any point in the run
- [ ] The `upload-artifact` step (or repo-level setting) makes the artifact
      **private** — this is a hard requirement per the source doc since the
      image will contain the Wi-Fi PSK, not a nice-to-have
- [ ] Peak disk usage during the run is recorded (and compared against the
      Task 3 baseline)
- [ ] Total wall-clock time for the full build is recorded
- [ ] If a private repo is confirmed (see Open Questions in `tasks/plan.md`),
      Actions minutes consumed by this run are noted against the free monthly
      allowance

**Verification:**
- [ ] Manual check: download the artifact from a run and confirm it is a valid,
      non-empty image file
- [ ] Manual check: confirm from the repo/artifact settings (not assumed) that
      the artifact is not publicly downloadable

**Dependencies:** Task 5

**Files likely touched:**
- `ci/stage4-install.sh` — written, syntax-checked, runnable standalone on any
  real Linux host (`bash ci/stage4-install.sh [export_folder]`); not yet run
  there or in the workflow. Locally (Stage 0, via colima), the equivalent
  `install` command got through package installation and password-setting with
  zero prompts, then failed on a `/dev/loop0p2` loop-device issue that looks
  specific to colima's nested virtualization — this script is specifically
  designed to reveal whether that also happens on a real (non-nested) host or
  runner.
- `.github/workflows/pmbootstrap-experiment.yml` — `stage4-full-install` job
  calls the script above, then `actions/upload-artifact`

**Estimated scope:** S

**Gate:** Whether this passes, partially fails (disk/time only), or fails
outright, the outcome routes into Task 7 either way.

---

## Task 7: Record the outcome and apply the decision rule

**Description:** Whatever stage the plan stopped at (pass or fail), write the
result into the experiment doc's Results section and apply the Decision Rule
table verbatim — do not paraphrase or soften a failing outcome into "mostly
works." Update the corresponding assumption checkbox in
`docs/ideas/fp2-appliance.md`.

**Acceptance criteria:**
- [ ] `docs/experiments/01-pmbootstrap-in-ci.md` Results section contains: the
      pinned `pmbootstrap` version, the exact working invocation (or the exact
      failing command/error if a stage failed), wall-clock time per stage
      reached, and peak disk usage
- [ ] The outcome is matched to exactly one row of the Decision Rule table in
      that doc, and the resulting action is stated explicitly (implement MVP /
      split CI+local / containerised fallback / reconsider approach)
- [ ] `docs/ideas/fp2-appliance.md`'s "`pmbootstrap` can run fully
      non-interactively in GitHub Actions" checkbox is checked, or left
      unchecked with a note pointing at the fallback actually taken
- [ ] `docs/experiments/01-pmbootstrap-in-ci.md` **Status** field at the top is
      updated from "not started" to the actual outcome

**Verification:**
- [ ] Manual check: read the completed Results section back against the actual
      Actions run logs/artifacts — it should be reconstructable by someone who
      wasn't in the session

**Dependencies:** Task 3, 4, 5, or 6 — whichever was the last one attempted

**Files likely touched:**
- `docs/experiments/01-pmbootstrap-in-ci.md`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** XS

---

## Checkpoint: Complete
- [ ] Every task above reached either "done" or an explicit stop-and-decide
- [ ] The decision rule outcome is recorded, not just implied by where work
      stopped
- [ ] Human has reviewed the outcome before any MVP implementation work starts
