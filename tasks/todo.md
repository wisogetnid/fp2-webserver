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
- [x] One job produces the full `pmbootstrap export` set for `fairphone-fp2` —
      run for real in `Dockerfile.pmbootstrap-dev`, all 13 export artifacts
      listed, `DONE!`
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
- [x] The key write stays **after** `init` — **found to matter for real, not just
      in theory** (see Verification below), and fixed accordingly
- [x] `ci/stage4-install.sh`'s throwaway `ssh-keygen` is not carried forward
- [x] No `set -x` anywhere; documented at the top of the script as a rule, not a
      preference
- [ ] No secret value appears anywhere in the job log — *asserted by design,
      confirmable only from a real run's downloaded log; a real dispatch is still
      needed for Actions' own log rendering/masking, which colima can't stand in
      for*
- [x] The access and recovery consequences written into
      `docs/ideas/fp2-appliance.md` — done as part of this task rather than
      deferred, since it was cheap and directly explains the password decision

**Deviation to note:** the artifact still uploads all of `export/`, so the rootfs
goes up roughly twice (full disk image plus the split boot/root images). Trimming
it needs the flashing procedure settled, and guessing wrong would break the first
real flash — left as a `TODO(iteration 2)` in the workflow rather than closed on
a guess.

**Two real bugs found by running this, not by reading it:**

1. **The init-ordering trap fired for real.** The first version of this script
   wrote the SSH key to `$HOME/.ssh/fp2_authorized.pub` in the *preflight* step —
   before `init` — even though the surrounding comment already warned this must
   not happen. Running it confirmed the warning: `init`'s wizard found the file
   (it matches the default `ssh_key_glob`), asked
   `Copy these public keys to the device? (y/n) [n]:`, and the driver's generic
   handler accepted the default, setting `ssh_keys=False` in the fresh config.
   The later explicit `pmbootstrap config ssh_keys True` happened to override
   that, so the run was not actually broken — but it was correct by accident,
   depending on an override to undo a wrong value rather than never setting the
   wrong value at all. Fixed by validating the key into a scratch path during
   preflight (keeps the fail-fast property) and only copying it to
   `$HOME/.ssh/fp2_authorized.pub` after `init`. Re-run confirmed the fix: `init`
   now logs `NOTE: No SSH public keys found to copy to the device.` — the
   documented auto-skip for no glob match — and the prompt never fires.
2. **`ls -lL` on the export folder could fail after a fully successful build.**
   Once the ordering fix let a run reach `install` + `export` cleanly (both
   logged `DONE!`), the script's own closing `ls -lL "$export_folder"` still
   failed to stat several symlink targets, and `set -e` turned that into a
   reported script failure despite the build having genuinely succeeded. Not
   fully root-caused (likely `export`'s own chroot re-initialisation for
   `mkinitfs`, logged as `chroot not initialized! This is a bug!` in
   pmbootstrap's own output — not something this pipeline should paper over
   quietly, but also not a reason to fail a successful build). Fixed by listing
   with plain `ls -l`, which lists the symlinks without needing to resolve them;
   real target verification belongs in Task 4 against the loop-mounted image,
   not in a closing diagnostic.

**Verification:**
- [x] Shell syntax clean; fail-fast path exercised locally — exits 1 with a clear
      message and does no work
- [x] `ssh-keygen -l -f` confirmed to exit 255 on a malformed key and 0 on a
      valid one, so `set -e` aborts the build. This also confirmed the
      fingerprint line prints the key's **comment** — the unmasked leak the plan
      warns about, and the reason to use a neutral comment
- [x] **Run for real**, end to end, in `Dockerfile.pmbootstrap-dev` with
      `FP2_ALLOW_THROWAWAY_IDENTITY=1`: preflight → setup → diagnostics → init
      (`device=fairphone-fp2 ui=none channel=v26.06`) → key registration
      (`ssh_key_glob=/home/builder/.ssh/fp2_authorized.pub ssh_keys=True`,
      correctly *after* the fix) → install (all 4 phases, `SET LOGIN PASSWORD`,
      `DONE!`) → export (all 13 artifacts, `DONE!`) → `ls -l`, exit 0. First
      attempt after both fixes; confirmed reproducible, not a fluke
- [x] Two earlier attempts (before the fixes above, and once more after only the
      first fix) hit Experiment 01's documented `/dev/loop0p2` failure at
      `PREPARE INSTALL BLOCKDEVICE` — confirming that failure is genuinely
      intermittent under colima's nested virtualization on macOS, as
      Experiment 01 suspected, not something this script's changes caused or fixed
- [x] **Dispatched for real on GitHub Actions** (run
      [35510817366](https://github.com/wisogetnid/fp2-webserver/actions/runs/35510817366),
      job `build and export`) — **passed on the first attempt**, no human input:
      - `pmbootstrap 3.11.1 @ 130b89d3c391596a1de9c12997b228b1e8a1f692` (pin holds
        on the real runner)
      - `device=fairphone-fp2 ui=none channel=v26.06`
      - `NOTE: No SSH public keys found to copy to the device.` during `init` —
        **the ordering fix holds on the real runner, not just under colima**: the
        confirm prompt did not fire, exactly as it didn't in the corrected local
        run
      - `ssh_key_glob=/home/runner/.ssh/fp2_authorized.pub ssh_keys=True` set
        correctly after `init`
      - `Register qemu binfmt (arm)` — self-registration confirmed again on a
        stock runner, no `docker/setup-qemu-action` needed
      - `install`: all 4 phases, `SET LOGIN PASSWORD FOR: 'user'`, `DONE!`
      - **No `/dev/loop0p2` error** — confirms that failure really is
        colima-specific, exactly as Experiment 01 suspected and this task's
        local runs reproduced twice
      - `export`: `DONE!`, `ls -l` (the second fix) listed all 12 symlinks
        cleanly, exit 0
      - Artifact `fairphone-fp2-image` uploaded: **215,955,112 bytes (~206MB)**,
        SHA256 `b5fdc9d85916aa02691cdc3e3c64de7bf4bb74575a269ac70b48be07448cf19c`,
        artifact ID `10605586281` — matches Experiment 01's 204MB baseline
      - **Wall-clock: 128 seconds** (job start to completion) — **3 billable
        minutes** for one job, vs. the experiment's ~7 minutes across four,
        confirming Decision 5's rationale for collapsing the jobs
- [x] Grepped the full downloaded log for the SSH key body
      (`ssh-ed25519`/`ssh-rsa`/`ecdsa-sha2`) — **not found anywhere**; only the
      `ssh-keygen -l` fingerprint line appears (`SHA256:Iwq8MN...`, comment
      correctly `no comment`). `FP2_SSH_PUBKEY` and `FP2_USER_PASSWORD` both
      show as `***` in the step's `env:` block — Actions' masking and the
      `env:`-not-`${{ }}` pattern both hold

**Dependencies:** Task 1

**Files touched:**
- `ci/build-image.sh` (new)
- `.github/workflows/build-image.yml` (new)
- `ci/lib/setup.sh`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** M

**DONE — verified locally twice (two real bugs found and fixed), then verified**
**for real on GitHub Actions: first dispatch, first attempt, clean pass.**

---

## Checkpoint: the pipeline exists
- [x] `secrets.SSH_PUBLIC_KEY` and `secrets.DEVICE_USER_PASSWORD` created
- [x] A single dispatch produces a downloadable image with no human input — run
      35510817366, artifact `fairphone-fp2-image` (206MB)
- [x] Wall-clock and billable minutes recorded — 128s / 3 billable minutes

**Checkpoint passed. Proceed to Phase 2 (Tasks 4 and 5) before Task 6 retires**
**the old experiment scripts.**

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
- [x] Read-only loop mount of the exported image's root partition (resolve the
      symlink first — `pmbootstrap export` writes symlinks, not copies).
      **Not** `losetup -Pfr` + `mount ${loop}p2` as originally planned — see the
      real bugs below for why
- [x] Asserts `authorized_keys` matches the expected key by **fingerprint**, not
      string equality
- [x] Asserts `/etc/shadow` has `root:!` and a `$6$` hash for `user`
- [x] Asserts no `/etc/ssh/ssh_host_*_key` exists — host keys are generated per
      device at first boot, and a build-time one would mean every flashed device
      shares a fingerprint
- [x] Asserts each exported file is present and non-empty — **refined during
      implementation**: only `fairphone-fp2.img` is a hard requirement; every
      other listed export is best-effort (dangling → `NOTE`, not a failure).
      See the real bugs below for why the original wording ("each") was wrong
- [x] Also greps the install output for `Public SSH keys not found` and fails if
      present — implemented in `ci/build-image.sh`'s install group (not in
      `verify-image.sh` itself), immediately after the install log is captured,
      since that's where the log exists and it's cheaper to catch it there
- [x] Notes `/etc/resolv.conf` content: pmbootstrap copies the **runner's** DNS
      config into the image. Printed as information; whether anything
      overwrites it at boot remains unverified without hardware (unchanged from
      the original plan — this needs iteration 2's boot test, not a script)

**Three real bugs found by running this, not by reading it:**

1. **`losetup -P` + `${loop}p2` is not reliable — switched to
   `--offset`/`--sizelimit`.** Under colima's nested virtualization, `losetup -P`
   created the base loop device fine, but the kernel's `p2` partition sub-node
   was not reliably openable (`fsconfig() failed: /dev/loop0p2: Can't open
   blockdev`) — the exact same class of limitation Experiment 01 already
   documented for pmbootstrap's own install. `partprobe` (the standard fix for
   "kernel hasn't rescanned yet") did **not** help, because the problem wasn't a
   stale scan — the sub-node genuinely couldn't be created in this environment.
   Fixed by reading partition 2's byte offset/size directly from the partition
   table (`parted -s "$img" unit B print`) and binding a loop device straight to
   that byte range with `losetup --offset --sizelimit`, which needs no partition
   sub-node to exist at all. Confirmed working against real data before
   finalizing: manually mounted a built image this way and read
   `authorized_keys`, `/etc/shadow`, and `/etc/ssh/` correctly.

2. **"Asserts each exported file is present and non-empty" was the wrong
   requirement, discovered by reading pmbootstrap's own source after hitting
   repeated, seemingly-random failures.** `pmbootstrap export`'s `symlinks()`
   (`pmb/commands/export.py`) unconditionally symlinks *every* export format it
   knows about — `{device}-boot.img`/`{device}-root.img` only exist for a
   `pmbootstrap install --split` build (confirmed from `_install.py`:
   `requires_split = flasher.get("split", False)`, and fp2's fastboot method
   doesn't set it); `uImage`/`uInitrd`/`vendor_boot.img`/`dtbo.img`/the
   recovery zip are legacy/optional formats this kernel's bootimg packaging
   doesn't produce either. **7 of the 13 listed export names are permanently
   dangling symlinks on every build of this device, on any host** — not a
   colima artifact, and not something a growing whitelist of exempted names was
   the right fix for (each fix uncovered the next dangling one). The real
   invariant: only `fairphone-fp2.img` (the combined flashable image) is
   non-negotiable; every other entry is best-effort — dangling is a `NOTE`,
   existing-but-empty is still a hard failure.
3. **`readlink -f` under `set -e` silently killed the script with no error
   message.** GNU `readlink -f` returns non-zero if any path component fails to
   resolve — which a genuinely dangling symlink's target does, by definition.
   `target="$(readlink -f "$entry")"` inside a `set -e` script therefore aborted
   the *entire script* the instant it hit `pmos-fairphone-fp2.zip` (whose target
   directory, `chroot_buildroot_armv7`, this build never creates) — with no
   error printed, because the abort happened at the assignment itself, before
   any of my own error-handling code ran. This is exactly the kind of silent
   failure this whole pipeline exists to eliminate. Fixed by switching every
   `readlink -f` that resolves a possibly-dangling export symlink to
   `readlink -m` (canonicalize-missing: resolves as far as possible, always
   exits 0), leaving the explicit `-e`/`-s` checks to actually decide pass/fail
   with a clear message.

**Verification:**
- [x] **Point the build at a different key and confirm it goes red** — run for
      real: baked in one throwaway key, then invoked `verify-image.sh` with a
      *different* freshly-generated key as the expected one.
      `ERROR: authorized_keys fingerprint does not match the expected key`,
      non-zero exit. Re-run with the correct key passed, and it succeeds
- [x] **Confirm the script leaves the image byte-identical (sha256 before/after)**
      — sha256 of the ~1GB image computed immediately before and immediately
      after a full `verify-image.sh` run: identical
      (`ff40bcbe...641fd` both times)
- [x] Full end-to-end run in `Dockerfile.pmbootstrap-dev`, all checks passing:
      fingerprint match, `root:!` + `$6$` confirmed, no host keys, 7 correctly-
      identified dangling exports noted (not failed), `fairphone-fp2.img`
      confirmed present and non-empty. Reproduced multiple times, not a fluke
- [x] Colima's `/dev/loop0p2` install-time flakiness (pmbootstrap's own, not
      this script's) continued to appear intermittently throughout testing —
      consistent with every other task in this plan, and resolved the same way:
      retry locally, confirm for real on GitHub Actions

**Dependencies:** Task 2+3

**Files touched:**
- `ci/verify-image.sh` (new)
- `ci/build-image.sh`
- `Dockerfile.pmbootstrap-dev`, `ci/lib/setup.sh` (added `jq` — see Task 5)

**Estimated scope:** M

**DONE — verified locally end-to-end, including both the positive and negative**
**paths, with three real bugs found and fixed by running it, not by reading it.**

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
- [x] `build-info.json` present in the artifact, valid JSON, every field
      populated — added `jq` to `ci/lib/setup.sh` and
      `Dockerfile.pmbootstrap-dev`'s package lists (kept in sync, per their own
      convention) to build it reliably rather than hand-rolling JSON escaping
- [x] Two builds from the same repo SHA differ only in timestamp and, if pmaports
      moved, the pmaports commit — **partially confirmed, with one genuine open
      finding, not glossed over:** all provenance fields
      (pmbootstrap/pmaports/channel/device/ui/repo commit) and the sha256 of
      `lk2nd.img`, `initramfs`, `vmlinuz`, and the device tree blob were
      **byte-identical** across two independent builds. Two files differed:
      `fairphone-fp2.img` — **expected**, since each build bakes a fresh random
      SSH key and password into `/etc/shadow`/`authorized_keys` (Decision 2), so
      the combined image's bytes are supposed to differ. `boot.img` — **not
      expected, and not explained.** Its declared inputs (kernel, initramfs)
      hashed identically between the two builds, so whatever packages them into
      the Android bootimg container isn't deterministic, for a reason not yet
      identified. Not chased further: an attempt to inspect `boot.img` directly
      hit the same not-fully-understood file-momentarily-inaccessible
      phenomenon already documented in `tasks/plan.md` Decision 7, and Decision
      4 already frames this iteration as recording provenance rather than
      guaranteeing full reproducibility — the manifest correctly making this
      specific drift *visible* is the acceptance criterion's actual point
- [x] sha256 of the flashable image published to `$GITHUB_STEP_SUMMARY` so a
      downloaded image can be checked before flashing — guarded to no-op when
      `$GITHUB_STEP_SUMMARY` is unset (true for every local run); **confirmed
      rendering with the correct SHA256 on the real dispatch** (checked
      directly in the Actions UI, since the downloaded step-log zip doesn't
      include the job summary page)

**Verification:**
- [x] `jq .` the file from a downloaded artifact — done locally (no `gh` auth
      available to download a real Actions artifact); valid JSON confirmed
- [x] Re-run and diff the two — see the acceptance criterion above for the full,
      honest result: mostly deterministic, one field expectedly not, one field
      unexpectedly not

**Dependencies:** Task 2+3

**Files touched:**
- `ci/build-image.sh`
- `ci/lib/setup.sh` (added `jq`)
- `Dockerfile.pmbootstrap-dev` (added `jq`, kept in sync)

**Estimated scope:** S

**DONE — verified locally with two independent builds, diffed. One open**
**finding recorded (`boot.img` non-determinism) rather than hidden.**

---

## Checkpoint: the image is trustworthy
- [x] The key is provably in the image (fingerprint-compared, not inferred) —
      confirmed positive *and* negative (mismatch correctly rejected)
- [x] The no-recoverable-secret invariant is enforced by a failing test —
      `ci/verify-image.sh`, run for real, both directions
- [x] The build is provably described — `build-info.json`, verified valid and
      mostly-deterministic, with the one exception named rather than hidden

**Confirmed for real** on GitHub Actions, run
[35516479808](https://github.com/wisogetnid/fp2-webserver/actions/runs/35516479808):

- `verify` group passed cleanly — fingerprint match, `root:!` + `$6$`
  confirmed, no host keys, all 7 known-conditional exports correctly logged as
  `NOTE` (dangling, expected) rather than failing the build, and the whole
  loop-mount check took **well under a second** with zero flakiness — the
  offset/sizelimit fix that colima needed clearly isn't fighting anything on
  the real runner
- `provenance` wrote a valid, fully-populated `build-info.json`;
  `repo_commit` correctly matched the dispatched commit (`0a1f3bd3...`)
- Artifact file count went from 6 (Task 2+3's dispatch) to 7 — `build-info.json`
  is included in the upload
- No secret material anywhere in the log: `env:` block shows `***` for both
  secrets, no raw key body found by grep
- 125s wall-clock (3 billable minutes) — essentially unchanged from Task
  2+3's 128s, confirming the added verify/provenance work costs almost nothing
- `$GITHUB_STEP_SUMMARY` **confirmed rendering**, with the flashable image's
  SHA256 printed — checked directly in the Actions UI (not visible in the
  downloaded step-log zip, which is why it needed a separate look rather than
  another dispatch)

**Bonus finding — resolves part of the `boot.img` open question from Task 5:**
comparing this run's manifest against the two local colima builds,
`lk2nd.img`/`initramfs`/`vmlinuz`/the device tree blob hash **identically
across all three builds, on two different platforms** (colima and
`ubuntu-latest`) — genuinely, provenly deterministic. `boot.img` produced a
*third* distinct hash here, ruling out "maybe it's colima" as an explanation.
Its non-determinism is real and reproducible, just still not root-caused.

---

## Task 6: Retire the spike, update the docs

**Description:** Delete `ci/stage1-smoke.sh` … `ci/stage4-install.sh` and
`.github/workflows/pmbootstrap-experiment.yml` — `build-image.sh` covers the same
ground and git history preserves them; two parallel pipelines is how the real one
rots. Keep `Dockerfile.pmbootstrap-dev` (documented contingency path and local
fast loop) and `ci/lib/*`.

**Acceptance criteria:**
- [x] One build pipeline in the repo, not two — `ci/` now holds only
      `build-image.sh`, `verify-image.sh`, `pmbootstrap-init-answers.py`, and
      `lib/`; `.github/workflows/` holds only `build-image.yml`
- [x] `README.md` no longer points at `fp2_appliance_build_plan.md`, which does
      not exist, and no longer describes the superseded plan
      (prometheus-node-exporter, Cloudflare, thermal tuning) that
      `docs/ideas/fp2-appliance.md` explicitly rejects — replaced with pointers
      to `docs/ideas/fp2-appliance.md`, the experiment doc, `ci/build-image.sh`,
      `.github/workflows/build-image.yml`, and `tasks/plan.md`/`todo.md`
- [x] `docs/experiments/01-pmbootstrap-in-ci.md` marked closed, pointing at the
      pipeline, with the artifact-privacy note rewritten rather than deleted —
      the rewrite explains *why* the note changed (base image now carries no
      recoverable secret, per Decision 2) rather than just deleting the old
      caveat, and explicitly does not extend that to the Wi-Fi PSK
- [x] The baked-key assumption checkbox in `docs/ideas/fp2-appliance.md` stays
      **unchecked**, with a note that the key is now provably in the image but
      nothing has booted. Checking it would be exactly the "theatre" that doc
      warns about
- [x] Host-key and `sudo` findings recorded as facts in the MVP doc — host-key
      finding added to the Recommended Direction's access paragraph (with the
      reflash-changes-host-key consequence named); the `sudo` finding was
      already recorded during Task 2+3 in the account-password MVP Scope
      bullet, cross-referenced rather than duplicated

**Verification:**
- [x] `grep -rn "stage[1-4]" --include='*.sh' --include='*.yml' .` returns
      nothing
- [x] `grep -rn "fp2_appliance_build_plan" .` returns nothing (the only hits
      are in this file's own task description, quoting the filename as part of
      describing what needed removing — not a live reference)

**Dependencies:** Task 5

**Files touched:**
- `ci/stage*.sh` (deleted)
- `.github/workflows/pmbootstrap-experiment.yml` (deleted)
- `README.md`
- `docs/experiments/01-pmbootstrap-in-ci.md`
- `docs/ideas/fp2-appliance.md`

**Estimated scope:** S

**DONE.**

---

## Checkpoint: Complete
- [x] A dispatch produces a verified, described `fairphone-fp2` image with no
      human input — run
      [35516479808](https://github.com/wisogetnid/fp2-webserver/actions/runs/35516479808):
      `verify` passed cleanly, `build-info.json` written and valid,
      `$GITHUB_STEP_SUMMARY` confirmed rendering with the correct SHA256
- [x] No secret in the repo, no secret in the log, no recoverable secret in the
      image — the last one enforced by a test (`ci/verify-image.sh`, run for
      real, both the positive and negative case)
- [ ] Human has reviewed before iteration 2 (Wi-Fi PSK, the `fp2-server` aport)
      begins — all six tasks in this plan are now done; this box is yours

**Not claimed by this iteration:** that the image boots, joins Wi-Fi, or is
reachable over SSH. That is the next assumption on the MVP list and it needs
hardware.

---

## How to verify what is code-complete but unrun

Tasks 1 and 2+3 have both been run for real via Route A below (Colima, not the
Mac directly — pmbootstrap cannot run natively there). That run found and fixed
two real bugs (see Task 2+3's verification notes) and reproduced Experiment 01's
`/dev/loop0p2` colima flakiness twice before a clean pass. What Route A cannot
cover — because `gh` is not authenticated in this environment and the two
secrets don't exist yet — is Route B.

**Route A — local, no secrets, no Actions minutes.** Confirms the init driver,
the channel pin, and the script's structure end-to-end, including `install` and
`export`. Colima's `/dev/loop0p2` failure (Stage 0's documented nested-
virtualisation ceiling) shows up intermittently — it is not deterministic, so a
single failing attempt is not evidence of a regression; retry a couple of times
before concluding otherwise.

```
colima start
docker build -f Dockerfile.pmbootstrap-dev -t pmb-dev .
docker run --privileged --rm -v "$PWD":/repo -w /repo pmb-dev \
    bash -c 'FP2_ALLOW_THROWAWAY_IDENTITY=1 bash ci/build-image.sh /tmp/export'
```

Expect `device=fairphone-fp2 ui=none channel=v26.06`, then (when colima
cooperates) `install` through all 4 phases and `export` listing all 13
artifacts, both ending in `DONE!`.

**Route B — the real thing, still needed.** Local success does not stand in for
this: Actions' own secret masking/log rendering can only be confirmed on
Actions itself, and it is the only way to tell whether `/dev/loop0p2` is purely
a colima artifact or can also appear on `ubuntu-latest` (Experiment 01's real
run suggests colima-only, but that was against the old four-stage scripts, not
this one). Requires both repository secrets to exist first:

- `SSH_PUBLIC_KEY` — a **dedicated** FP2 key with a **neutral comment**. The
  comment is baked into the image and printed unmasked in the build log.
- `DEVICE_USER_PASSWORD` — 32 random bytes generated offline, kept in a password
  manager. Actions secrets are write-only, so the password manager is the source
  of truth; it cannot be read back from the GitHub UI.

Then dispatch `build fp2 base image` and read the log rather than the badge —
per this file's standing rule, a green job is not the evidence.
