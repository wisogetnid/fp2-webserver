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

# Implementation Plan: Experiment 01 — `pmbootstrap` in CI

## Overview

This is a spike, not a feature build: the goal is to answer, as cheaply as possible,
whether `pmbootstrap` can be driven fully non-interactively on a GitHub Actions
Linux runner to produce a `fairphone-fp2` image. The source document
(`docs/experiments/01-pmbootstrap-in-ci.md`) already specifies a staged plan
(Stage 0–4), seven unknowns to resolve, and a decision rule. This plan does not
change that structure — it breaks each stage into a task with concrete acceptance
criteria, files touched, and a hard stop-on-failure gate, because the experiment
doc is explicit that pushing past a failed stage wastes the time box.

Nothing in `docs/ideas/fp2-appliance.md` (the MVP) should be started until this
experiment reaches a decision-rule outcome. That is the whole point of numbering it
Experiment 01.

## Architecture Decisions

- **Stages are sequential gates, not a backlog.** Each task below corresponds to
  one stage. A task is only started once the prior one's acceptance criteria pass.
  A failing task ends the plan at that point and routes to the decision rule
  table in the experiment doc — it does not get "worked around" to reach the next
  task.
- **Stage 0 runs locally, not in CI**, specifically to avoid paying for `git push`
  iteration cycles while the exact non-interactive flags are still unknown. Its
  output (a working invocation) is the input to every later stage.
- **The time box (half a day) is a plan-level checkpoint, not a per-task one.** If
  Stage 2 (Task 3) is not passing by then, the contingency in the experiment doc
  (committed `Dockerfile`, local `docker run` builds) is taken instead of
  continuing to Task 4/5.
- **Task list target:** `tasks/todo.md` in this repo (no external tracker is
  designated in `AGENTS.md`).

## Task List

### Phase 0: Baseline
- [ ] Task 1: Pin the `pmbootstrap` version and record it

### Phase 1: Local iteration (fast feedback, no CI cost)
- [ ] Task 2: Stage 0 — non-interactive `init`/`install` in a local container

### Checkpoint: After Task 2
- [ ] A working non-interactive `pmbootstrap init` + `install` invocation exists
      and is written down (not just proven interactively in a shell)
- [ ] Review with human before spending any CI minutes

### Phase 2: CI stages (each gated on the previous passing)
- [ ] Task 3: Stage 1 — runner smoke test workflow
- [ ] Task 4: Stage 2 — non-interactive `init` in CI
- [ ] Task 5: Stage 3 — trivial armv7 package build in CI
- [ ] Task 6: Stage 4 — full image build, export, private artifact upload

### Checkpoint: After each of Tasks 3–6
- [ ] The specific stage's "Proves" criterion (per the experiment doc) is met
- [ ] If the stage failed: stop, do not start the next task, go to Task 7 instead

### Phase 3: Close-out
- [ ] Task 7: Record the outcome and apply the decision rule

### Checkpoint: Complete
- [ ] `docs/experiments/01-pmbootstrap-in-ci.md` Results section is filled in
- [ ] The relevant checkbox in `docs/ideas/fp2-appliance.md` Key Assumptions is
      checked or explicitly struck through with the fallback noted
- [ ] A named next step exists: "implement the MVP as written" or "fall back to
      containerised local build" or "reconsider the approach" — never left open

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Iterating on Stage 2's flags directly via `git push` | High (burns the time box on Actions queue latency) | Task 2 (Stage 0) is mandatory before Task 3; do not skip it even though it feels like a detour |
| Scope creep into building the real `fp2-server` package during Stage 3 | Medium (a failure becomes ambiguous — toolchain or APKBUILD?) | Task 5's acceptance criteria explicitly require a throwaway aport, not `fp2-server` |
| Treating a partial pass as a full pass | High (the MVP gets implemented on a false premise) | Task 7 requires reading the outcome against the decision rule table verbatim, not summarizing from memory |
| Wi-Fi PSK or other secrets leaking via a public artifact | High (credential leak) | Task 6's acceptance criteria require the `upload-artifact` step to set private/restricted visibility before any real invocation |
| Runner disk exhaustion mid-build (Stage 4) | Medium (wastes the build minutes already spent) | Task 3 already records the disk baseline; Task 6 checks it against actual chroot+image size before assuming headroom |

## Open Questions

- Should Stage 0's container recipe (Task 2) be committed to the repo (e.g. a
  `Dockerfile.pmbootstrap-dev`) so it doubles as the contingency path, or treated
  as disposable local-only scratch work? The experiment doc notes it "is also the
  contingency plan... if it succeeds" — recommend committing it, but confirm
  before Task 2 starts.
- Is this a private repo? Task 6 and the experiment doc both assume Actions
  minutes are billed and that the artifact must be marked private (Wi-Fi PSK). If
  the repo is public this needs resolving before Task 6, not during it.
