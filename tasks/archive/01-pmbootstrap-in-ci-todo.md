> **ARCHIVED — Experiment 01 is closed.** Outcome: PASSED, all four stages, run
> [35466878642](https://github.com/wisogetnid/fp2-webserver/actions/runs/35466878642).
> Decision rule applied: *implement the MVP as written.*
>
> Two things in here are now out of date and are left unedited on purpose, so the
> record reads as it did at the time:
>
> - The "this repo has no GitHub remote yet" session note is false — the remote
>   exists and the runs happened against it.
> - The remaining unchecked boxes were all the repo-visibility gate ("is the
>   artifact private?"). That gate was **not** closed by checking the setting. It
>   was closed by design: the iteration-1 pipeline builds an image that carries no
>   recoverable secret, and asserts that per build. Artifacts stay private anyway
>   as defence in depth. See `tasks/plan.md`.
>
> Superseded by `tasks/plan.md` (Iteration 1: the FP2 base-image pipeline).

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
- [x] The workflow run completes `pmbootstrap init` with no human input and no
      hung/timed-out step waiting on stdin — failed once in run 96041526819 on
      a bug in our own driver script (hardcoded `cwd="/home/builder"`, doesn't
      exist on the runner). Fixed (`os.path.expanduser("~")`) and **passed for
      real in run 35466878642**.
- [x] The resulting config (device, UI) is verified in the log, e.g. via
      `pmbootstrap config` or equivalent introspection — `device=fairphone-fp2
      ui=none` printed in the passing run's log
- [x] This step's failure mode (if it fails) is captured verbatim in
      `docs/experiments/01-pmbootstrap-in-ci.md` Results — this is the doc's
      named "single most likely blocker," so a failure here is expected to be
      diagnostic, not surprising
      — done, and the diagnosis is "our script's bug," not "pmbootstrap's
      wizard," which is itself a useful, recorded distinction

**Verification:**
- [x] Manual check: Actions run log for the `init` step, confirmed against the
      Stage 0 invocation from Task 2 — matches

**Dependencies:** Task 2, Task 3

**Files likely touched:**
- `ci/pmbootstrap-init-answers.py` — fixed the hardcoded `cwd`
- `ci/stage2-init.sh` + `ci/lib/init.sh` — passed in the real workflow
- `.github/workflows/pmbootstrap-experiment.yml` — `stage2-init` job just calls
  the script above

**Estimated scope:** S

**PASSED for real (run 35466878642), after one fixed bug (run 96041526819).**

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
- [x] `pmbootstrap build --arch=armv7 --force hello-world` succeeds in the
      workflow — **passed in run 35466878642**
- [x] If `binfmt_misc`/`qemu-user-static` setup turns out to be required on a
      stock runner (it was not required locally, pmbootstrap self-registered
      it), the commented-out `docker/setup-qemu-action` step in the workflow is
      uncommented and its necessity confirmed
      — not required: `Register qemu binfmt (arm)` appeared automatically in
      the real run's log too, commented-out step left as-is
- [x] Build wall-clock time for this trivial package is recorded from the real
      Actions run — **51 seconds** (local colima estimate was ~29s; the real
      number is the one that matters, and it's still well under a minute)

**Verification:**
- [x] Manual check: Actions run log shows the armv7 package build succeeding

**Dependencies:** Task 4

**Files likely touched:**
- `ci/stage3-build.sh` — passed in the real workflow
- `.github/workflows/pmbootstrap-experiment.yml` — `stage3-build` job just
  calls the script above

**Estimated scope:** S

**PASSED for real (run 35466878642).**

---

## Task 6: Stage 4 — full image build, export, and artifact upload

**Description:** Run `pmbootstrap install` + `pmbootstrap export`, then upload
the resulting image with `actions/upload-artifact`. This is the pass criterion
for the whole experiment, and it resolves unknowns 3, 6, and 7 (SSH/password
flags, real disk usage, real wall-clock and cost).

**Acceptance criteria:**
- [x] The workflow produces a downloadable image artifact for `fairphone-fp2`
      with no human input at any point in the run — `fairphone-fp2-experiment-image`,
      204MB, artifact ID 10591727238
- [ ] The `upload-artifact` step (or repo-level setting) makes the artifact
      **private** — this is a hard requirement per the source doc since the
      image will contain the Wi-Fi PSK, not a nice-to-have
      — **not directly confirmed.** An unauthenticated GitHub API request for
      this repo returned 404 (consistent with private), but that's an indirect
      signal, not a read of the actual setting. Check Settings → General →
      Danger Zone (or the repo's visibility badge) directly before this
      workflow ever touches a real secret.
- [x] Peak disk usage during the run is recorded (and compared against the
      Task 3 baseline) — 14G free (Stage 1 baseline) → 13G free (after Stage 4
      install) — well under 1GB consumed by the whole build
- [x] Total wall-clock time for the full build is recorded — Stage 4 alone
      (`install` + `export` + upload) took ~131s; all four stages combined,
      ~254s (~4.2 minutes) of wall-clock, across four independent runner VMs
- [ ] If a private repo is confirmed (see Open Questions in `tasks/plan.md`),
      Actions minutes consumed by this run are noted against the free monthly
      allowance
      — pending the repo-visibility confirmation above; rough estimate is ~7
      billable minutes (each of 4 jobs rounded up to the next whole minute)

**Verification:**
- [x] Manual check: download the artifact from a run and confirm it is a valid,
      non-empty image file — 204MB uploaded, includes `fairphone-fp2.img`,
      `boot.img`, `dtbo.img`, and the rest of the usual `pmbootstrap export` set
- [ ] Manual check: confirm from the repo/artifact settings (not assumed) that
      the artifact is not publicly downloadable — see the unchecked item above

**Dependencies:** Task 5

**Files likely touched:**
- `ci/stage4-install.sh` — passed in the real workflow. The `/dev/loop0p2`
  failure from local Stage 0 (via colima) **did not occur** on the real
  runner — confirms that was colima's own nested-virtualization ceiling, not a
  pmbootstrap-in-CI issue.
- `.github/workflows/pmbootstrap-experiment.yml` — `stage4-full-install` job
  calls the script above, then `actions/upload-artifact`

**Estimated scope:** S

**PASSED for real (run 35466878642).** One follow-up before this is fully
closed out: confirm repo visibility directly (see unchecked items above).

---

## Task 7: Record the outcome and apply the decision rule

**Description:** Whatever stage the plan stopped at (pass or fail), write the
result into the experiment doc's Results section and apply the Decision Rule
table verbatim — do not paraphrase or soften a failing outcome into "mostly
works." Update the corresponding assumption checkbox in
`docs/ideas/fp2-appliance.md`.

**Acceptance criteria:**
- [x] `docs/experiments/01-pmbootstrap-in-ci.md` Results section contains: the
      pinned `pmbootstrap` version (3.11.1), the exact working invocation
      (`ci/pmbootstrap-init-answers.py` + the `ci/stage*.sh` scripts), wall-clock
      time per stage reached (~20s/25s/51s/131s), and peak disk usage (14G → 13G
      free)
- [x] The outcome is matched to exactly one row of the Decision Rule table in
      that doc, and the resulting action is stated explicitly — **"All stages
      pass" → "Implement the MVP as written."**
- [x] `docs/ideas/fp2-appliance.md`'s "`pmbootstrap` can run fully
      non-interactively in GitHub Actions" checkbox is checked, or left
      unchecked with a note pointing at the fallback actually taken
      — checked
- [x] `docs/experiments/01-pmbootstrap-in-ci.md` **Status** field at the top is
      updated from "not started" to the actual outcome — **PASSED**

**Verification:**
- [x] Manual check: read the completed Results section back against the actual
      Actions run logs/artifacts — it should be reconstructable by someone who
      wasn't in the session — cross-checked line-by-line against the downloaded
      log archives for runs 96041526819 and 35466878642

**Dependencies:** Task 3, 4, 5, or 6 — whichever was the last one attempted

**Files likely touched:**
- `docs/experiments/01-pmbootstrap-in-ci.md`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** XS

**DONE.**

---

## Checkpoint: Complete
- [x] Every task above reached either "done" or an explicit stop-and-decide —
      Tasks 1–7 all passed
- [x] The decision rule outcome is recorded, not just implied by where work
      stopped — "All stages pass" → implement the MVP as written
- [ ] Human has reviewed the outcome before any MVP implementation work starts
      — pending your review of this experiment before Experiment 01 is closed
      and MVP work (per `docs/ideas/fp2-appliance.md`) begins
