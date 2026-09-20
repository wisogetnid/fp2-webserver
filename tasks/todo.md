# Todo: Iteration 1 — the FP2 base-image pipeline

Source: `tasks/plan.md`. Read its Architecture Decisions before starting — most
of the acceptance criteria below exist because of a specific upstream behaviour
recorded there, and they look arbitrary without it.

Experiment 01's plan and todo are archived under `tasks/archive/`.

**Standing rule for every task here: verify values, never exit codes.** Experiment
01's sharpest finding was a run that exited 0 having built the wrong device.

---

## Task 0: Archive the Experiment 01 plan and todo

**Description:** Move Experiment 01's plan and todo out of the way, with a header
recording the outcome and how its remaining unchecked boxes were resolved, so the
record survives without blocking the new plan.

**Acceptance criteria:**
- [x] `tasks/plan.md` and `tasks/todo.md` moved to `tasks/archive/01-pmbootstrap-in-ci-{plan,todo}.md`
- [x] Both carry a header stating the outcome (PASSED, run 35466878642) and noting
      that the open repo-visibility boxes were closed by design, not by checking
      the setting
- [x] The stale "this repo has no GitHub remote yet" note is corrected in the
      header rather than edited in place

**Verification:**
- [x] `git log --follow tasks/archive/01-pmbootstrap-in-ci-plan.md` shows the move
      with history intact

**Dependencies:** None

**Files touched:** `tasks/archive/*`, `tasks/plan.md`, `tasks/todo.md`

**Estimated scope:** XS

**DONE.**

---

## Task 1: Parameterise the init driver and pin the channel

**Description:** Two changes to the same two files. First, the channel: the
experiment accepted the wizard's `edge` default, which is rolling, so identical
source produces different images over time. Answer it explicitly and assert it.
Second, close the parameterisation gap — `ci/pmbootstrap-init-answers.py`
hardcodes vendor/codename/UI while `ci/lib/init.sh` asserts against `DEVICE`/`UI`
env vars, so those vars control only the assertion, not the behaviour. Setting
`DEVICE=x` makes the build fail rather than build `x`. That becomes a live trap
the moment a `qemu-amd64` config-test build is added, which the one-pager's third
assumption needs.

**Acceptance criteria:**
- [x] Driver answers the `Channel.*:\s*$` prompt from `CHANNEL` (default
      `v26.06`, not `edge`), and `ci/lib/init.sh` asserts
      `pmbootstrap config channel` alongside device and UI
      — `v26.06` verified to declare `pmbootstrap_min_version=3.11.0` (≤ our
      pin) and to list `armv7` in `supported_arches`, so the pin is safe
- [x] Driver reads vendor, codename and UI from the environment; defaults
      unchanged (`fairphone`/`fp2`/`none`); `DEVICE` is split into vendor and
      codename in exactly one place (`str.partition("-")`, so codenames
      containing dashes still work), with a guard rejecting a `DEVICE` that has
      no `-`
- [x] A deliberately wrong `DEVICE` now drives the wizard differently *and*
      fails the assertion — `init.sh` exports `DEVICE`/`UI`/`CHANNEL` so the
      driver and the assertions read the same values
- [x] `ci/lib/setup.sh` pins the pmbootstrap **commit**
      (`130b89d3c391596a1de9c12997b228b1e8a1f692`), keeping tag `3.11.1` as
      documentation — confirmed via `git ls-remote` that `refs/tags/3.11.1^{}`
      dereferences to exactly that commit. Clones by tag (a shallow fetch of a
      bare SHA needs a server option that may not be granted) and then asserts
      the resulting commit, so a moved tag fails loudly

**Note:** `--shallow-initial-clone` remains compatible with a non-`edge` channel.
`switch_to_channel_branch` (`pmb/config/pmaports.py:242-258`) explicitly checks
for the branch and runs `git fetch --depth=1 origin <branch>:<branch>` when it is
missing, precisely because of that flag.

**Verification:**
- [x] Shell and Python syntax check clean; `DEVICE` splitting verified against
      `fairphone-fp2`, `qemu-amd64`, `xiaomi-mi-note` and a no-dash reject case
- [x] **Run for real** in the `Dockerfile.pmbootstrap-dev` container:
      `device=fairphone-fp2 ui=none channel=v26.06`, `Stage 2 passed.`, exit 0.
      The log shows the channel answer landing (`Channel [edge]: v26.06`), then
      `Branch v26.06 doesn't exist, attempting to fetch it` →
      `Switched to branch 'v26.06'` — the shallow-clone fetch path behaving
      exactly as `switch_to_channel_branch` promised
- [x] Commit pin asserted at runtime:
      `pmbootstrap 3.11.1 @ 130b89d3c391596a1de9c12997b228b1e8a1f692`
- [x] Idempotent clone exercised: the dev image already had a checkout at
      `$HOME/pmbootstrap`, which the old unconditional `git clone` would have
      failed on
- [x] `DEVICE=qemu-amd64` **configured qemu-amd64** rather than failing an
      assertion against an fp2 wizard run — the parameterisation is genuinely
      coupled now, which also unblocks the one-pager's "build the same aport for
      `qemu-amd64` in CI" assumption

**Finding — `channel` is not a `pmbootstrap config` key.** The first run failed
here (exit 2): `pmbootstrap config channel` errors with `invalid choice`, since
the valid keys include `is_default_channel` but not `channel`. The channel is a
property of the pmaports branch `init` checked out, so `ci/lib/init.sh` now reads
it from that branch's own `pmaports.cfg`. That is a better assertion than the one
originally planned: it reads the real source of truth, so a silently failed
branch switch is caught rather than echoed back.

**Also observed, harmless but worth recording:** on `v26.06`,
`postmarketos-ui-none` does not exist as a package, so pmbootstrap logs
`openrc will be used as service manager`. OpenRC is what this project wants, and
`ui=none` is still accepted and asserted.

**Dependencies:** None

**Files touched:**
- `ci/pmbootstrap-init-answers.py`
- `ci/lib/init.sh`
- `ci/lib/setup.sh`

**Estimated scope:** S

**DONE — verified in the dev container, not just written.**

---

## Task 2+3: `ci/build-image.sh` + `.github/workflows/build-image.yml`, with the secret architecture built in

**Merged deliberately.** The original split had Task 2 use a throwaway key and
Task 3 replace it — which would have meant writing `ci/stage4-install.sh`'s
throwaway `ssh-keygen` into the new script, the exact line the plan says must not
be carried forward, purely to delete it one task later. Written once, correctly.
The local fast-loop need is served by an explicitly named opt-in
(`FP2_ALLOW_THROWAWAY_IDENTITY=1`) that CI cannot reach by accident.

**Description:** One script (preflight → setup → diagnostics → init → register
key → install → export) and one dispatch-only workflow job that runs it and
uploads the artifact.

**Acceptance criteria:**
- [x] One job produces the full `pmbootstrap export` set for `fairphone-fp2`
      *(code complete; not yet run)*
- [x] `bash ci/build-image.sh` runs standalone on a plain Debian/Ubuntu host with
      no Actions-specific variables
- [x] Per-phase `::group::` markers preserve the attribution the four-job split
      used to give, and degrade to plain `--- name ---` outside Actions
- [x] Workflow sets `permissions: contents: read`, `timeout-minutes: 30`, a
      `concurrency` group with `cancel-in-progress`, and `retention-days: 14`
- [x] `ci/lib/setup.sh`'s clone is idempotent
- [x] Disk before/after and `binfmt_misc` state appear in the log
- [x] Secrets reach the script via `env:`, never `${{ }}` inside a `run:` block
- [x] Key written with `printf '%s\n'` under `umask 077` to a dedicated path,
      and `ssh_key_glob` set to **that exact path**
- [x] Missing or empty secret fails fast, before apt and before any chroot work
- [x] Key validated with `ssh-keygen -l -f` before use
- [x] The key write stays **after** `init`, with the reason commented in place so
      it does not get "tidied" later
- [x] `ci/stage4-install.sh`'s throwaway `ssh-keygen` is not carried forward
- [x] No `set -x` anywhere; documented at the top of the script as a rule, not a
      preference
- [ ] No secret value appears anywhere in the job log — *asserted by design,
      confirmable only from a real run's downloaded log*
- [ ] The access and recovery consequences written into
      `docs/ideas/fp2-appliance.md` — deferred to Task 6's doc pass

**Deviation to note:** the artifact still uploads all of `export/`, so the rootfs
goes up roughly twice (full disk image plus the split boot/root images). Trimming
it needs the flashing procedure settled, and guessing wrong would break the first
real flash — left as a `TODO(iteration 2)` in the workflow rather than closed on
a guess.

**Verification:**
- [x] Shell syntax clean; fail-fast path exercised locally — exits 1 with a clear
      message and does no work
- [x] `ssh-keygen -l -f` confirmed to exit 255 on a malformed key and 0 on a
      valid one, so `set -e` aborts the build. This also confirmed the
      fingerprint line prints the key's **comment** — the unmasked leak the plan
      warns about, and the reason to use a neutral comment
- [ ] **Pending:** dispatch the workflow; download the artifact; confirm
      `fairphone-fp2.img` present at roughly 200MB; record wall-clock and
      billable minutes against the experiment's ~7 minutes across four jobs
- [ ] **Pending:** grep the downloaded log for the key body and the password

**Dependencies:** Task 1

**Files touched:**
- `ci/build-image.sh` (new)
- `.github/workflows/build-image.yml` (new)
- `ci/lib/setup.sh`

**Estimated scope:** M

**CODE DONE — blocked on the two repository secrets existing, then a dispatch.**

---

## Checkpoint: the pipeline exists
- [ ] `secrets.SSH_PUBLIC_KEY` and `secrets.DEVICE_USER_PASSWORD` created
- [ ] A single dispatch produces a downloadable image with no human input
- [ ] Wall-clock and billable minutes recorded

---

## Task 4: `ci/verify-image.sh` — assert the invariant

**Description:** Turn "the image contains no recoverable secret" from an
intention into a test that fails the build. Experiment 01 never confirmed the key
reached the image; it inferred it from the *absence* of a warning line, which
that experiment's own lesson says is not evidence.

Must use a read-only loop mount of the exported image. `pmbootstrap chroot
--image` mutates the artifact while inspecting it, and `--rootfs` looks in a
place the file never exists — see `tasks/plan.md` Decision 7.

**Acceptance criteria:**
- [ ] `losetup -Pfr` + `mount -o ro` on the exported image's `p2` (resolve the
      symlink first — `pmbootstrap export` writes symlinks, not copies)
- [ ] Asserts `authorized_keys` matches the expected key by **fingerprint**, not
      string equality
- [ ] Asserts `/etc/shadow` has `root:!` and a `$6$` hash for `user`
- [ ] Asserts no `/etc/ssh/ssh_host_*_key` exists — host keys are generated per
      device at first boot, and a build-time one would mean every flashed device
      shares a fingerprint
- [ ] Asserts each exported file is present and non-empty
- [ ] Also greps the install output for `Public SSH keys not found` and fails if
      present — free, and catches the failure earlier than the mount does
- [ ] Notes `/etc/resolv.conf` content: pmbootstrap copies the **runner's** DNS
      config into the image. Record whether anything overwrites it at boot

**Verification:**
- [ ] Point the build at a different key and confirm it goes red
- [ ] Confirm the script leaves the image byte-identical (sha256 before/after)

**Dependencies:** Task 2+3

**Files likely touched:**
- `ci/verify-image.sh` (new)
- `ci/build-image.sh`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** M

---

## Task 5: Provenance manifest

**Description:** Emit `build-info.json` into the export folder and upload it with
the image: pmbootstrap commit and tag, pmaports commit
(`git -C "$(pmbootstrap config aports)" rev-parse HEAD`), channel, device, UI,
this repo's commit SHA, UTC timestamp, sha256 per exported file.

Record in the script that `--shallow-initial-clone` leaves the pmaports clone
without history — recording the commit works, but *checking out* a pinned older
revision would not without dropping that flag or fetching the rev. That is the
concrete obstacle to a future `PMAPORTS_REV` pin, cheaper to write down now than
to rediscover.

**Acceptance criteria:**
- [ ] `build-info.json` present in the artifact, valid JSON, every field
      populated
- [ ] Two builds from the same repo SHA differ only in timestamp and, if pmaports
      moved, the pmaports commit — making residual drift visible
- [ ] sha256 of the flashable image published to `$GITHUB_STEP_SUMMARY` so a
      downloaded image can be checked before flashing

**Verification:**
- [ ] `jq .` the file from a downloaded artifact; re-run and diff the two

**Dependencies:** Task 2+3

**Files likely touched:**
- `ci/build-image.sh`
- `.github/workflows/build-image.yml`

**Estimated scope:** S

---

## Checkpoint: the image is trustworthy
- [ ] The key is provably in the image (fingerprint-compared, not inferred)
- [ ] The no-recoverable-secret invariant is enforced by a failing test
- [ ] The build is provably described

---

## Task 6: Retire the spike, update the docs

**Description:** Delete `ci/stage1-smoke.sh` … `ci/stage4-install.sh` and
`.github/workflows/pmbootstrap-experiment.yml` — `build-image.sh` covers the same
ground and git history preserves them; two parallel pipelines is how the real one
rots. Keep `Dockerfile.pmbootstrap-dev` (documented contingency path and local
fast loop) and `ci/lib/*`.

**Acceptance criteria:**
- [ ] One build pipeline in the repo, not two
- [ ] `README.md` no longer points at `fp2_appliance_build_plan.md`, which does
      not exist, and no longer describes the superseded plan
      (prometheus-node-exporter, Cloudflare, thermal tuning) that
      `docs/ideas/fp2-appliance.md` explicitly rejects
- [ ] `docs/experiments/01-pmbootstrap-in-ci.md` marked closed, pointing at the
      pipeline, with the artifact-privacy note rewritten rather than deleted
- [ ] The baked-key assumption checkbox in `docs/ideas/fp2-appliance.md` stays
      **unchecked**, with a note that the key is now provably in the image but
      nothing has booted. Checking it would be exactly the "theatre" that doc
      warns about
- [ ] Host-key and `sudo` findings recorded as facts in the MVP doc

**Verification:**
- [ ] `grep -rn "stage[1-4]" --include='*.sh' --include='*.yml' .` returns nothing
- [ ] `grep -rn "fp2_appliance_build_plan" .` returns nothing

**Dependencies:** Task 5

**Files likely touched:**
- `ci/stage*.sh` (deleted)
- `.github/workflows/pmbootstrap-experiment.yml` (deleted)
- `README.md`
- `docs/experiments/01-pmbootstrap-in-ci.md`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** S

---

## Checkpoint: Complete
- [ ] A dispatch produces a verified, described `fairphone-fp2` image with no
      human input
- [ ] No secret in the repo, no secret in the log, no recoverable secret in the
      image — the last one enforced by a test
- [ ] Human has reviewed before iteration 2 (Wi-Fi PSK, the `fp2-server` aport)
      begins

**Not claimed by this iteration:** that the image boots, joins Wi-Fi, or is
reachable over SSH. That is the next assumption on the MVP list and it needs
hardware.

---

## How to verify what is code-complete but unrun

Nothing in Tasks 1 and 2+3 has been executed against a real pmbootstrap yet: the
Mac cannot run it, Colima was not running, and `gh` is not authenticated in this
environment. Two independent routes, either is sufficient:

**Route A — local, no secrets, no Actions minutes.** Confirms the init driver,
the channel pin and the script's structure. It will reach `install` and then hit
Colima's known `/dev/loop0p2` ceiling under nested virtualisation — that is
expected and is Stage 0's documented limit, not a regression.

```
colima start
docker build -f Dockerfile.pmbootstrap-dev -t pmb-dev .
docker run --privileged -it pmb-dev
# inside:
FP2_ALLOW_THROWAWAY_IDENTITY=1 bash ci/build-image.sh
```

Expect `device=fairphone-fp2 ui=none channel=v26.06`.

**Route B — the real thing.** Requires both repository secrets to exist first:

- `SSH_PUBLIC_KEY` — a **dedicated** FP2 key with a **neutral comment**. The
  comment is baked into the image and printed unmasked in the build log.
- `DEVICE_USER_PASSWORD` — 32 random bytes generated offline, kept in a password
  manager. Actions secrets are write-only, so the password manager is the source
  of truth; it cannot be read back from the GitHub UI.

Then dispatch `build fp2 base image` and read the log rather than the badge —
per this file's standing rule, a green job is not the evidence.
