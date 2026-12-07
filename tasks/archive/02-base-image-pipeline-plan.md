# Implementation Plan: Iteration 1 — the FP2 base-image pipeline

## Overview

Experiment 01 (`docs/experiments/01-pmbootstrap-in-ci.md`) PASSED: four chained
GitHub Actions jobs drove `pmbootstrap` 3.11.1 non-interactively on stock
`ubuntu-latest` and produced a 204MB `fairphone-fp2` image artifact with no
human input, in under 5 minutes of wall-clock. Its decision rule resolved to
*implement the MVP as written*.

That experiment proved feasibility using throwaway values and a deliberately
wasteful shape: four runner VMs, each re-running full setup, each proving one
unknown. It is a spike, not a build.

This iteration promotes it into a real pipeline: **one workflow, one script, one
`fairphone-fp2` base image, built against a pinned channel, carrying a real SSH
identity from GitHub Actions secrets and no recoverable secret of its own.**

Deliberately out of scope: the Wi-Fi PSK, the `fp2-server` aport, Pinggy, and
any on-hardware boot test. Those are iteration 2 and they need hardware.

Task list target: `tasks/todo.md`. Experiment 01's plan and todo are archived
under `tasks/archive/`.

## Architecture Decisions

### 1. Pin the channel, not just the tool

The single most important correction to the experiment's setup. The Stage 4 log
shows `Channel [edge]` accepted as the wizard default — a **rolling** channel,
with `v26.06: Latest release / Recommended for best stability` listed right
beside it. Two builds a week apart produce different images from identical
source, which directly contradicts the one-pager's premise that CI is *"the only
place a genuinely reproducible build can happen."* A clean runner pulling a
moving target is not a reproducible build.

Fix: answer the `Channel` prompt explicitly in the pexpect driver and assert it
afterwards. It is the difference between reproducible and merely clean.

Note the asymmetry with device and UI, found by running it: **`channel` is not a
`pmbootstrap config` key** — the valid set includes `is_default_channel` but not
`channel`. The channel is a property of the pmaports branch that `init` checked
out, so the assertion reads `channel=` from that branch's own `pmaports.cfg`
(via `pmbootstrap config aports`). That is the better check anyway: it reads the
state the build will actually use, so a silently failed branch switch is caught
rather than echoed back.

Verified in the dev container: `Channel [edge]: v26.06` →
`Branch v26.06 doesn't exist, attempting to fetch it` →
`Switched to branch 'v26.06'`, ending at `device=fairphone-fp2 ui=none
channel=v26.06`. The shallow-clone fetch path in `switch_to_channel_branch`
handles the non-default channel exactly as its comment promises.

Related: `ci/lib/setup.sh` clones pmbootstrap by tag, and the real log says
`warning: refs/tags/3.11.1 ... is not a commit!` before `switching to
'130b89d3c391596a1de9c12997b228b1e8a1f692'`. A tag is mutable; pin the commit
and keep the tag alongside it as documentation.

What still floats after this: Alpine mirror package versions. That is why the
build also emits a manifest (Decision 4) — the remaining drift becomes visible
rather than invisible.

### 2. The image carries no recoverable secret — enforced, not intended

Artifacts inherit repository visibility, so "upload it as a private artifact" is
not durable: every image ever built becomes world-readable the day the repo
flips, and retention makes that window wide.

So the image is built to carry nothing worth recovering:

- **Root is locked.** `setup_login()` runs `passwd -l root`
  (`pmb/install/_install.py:280-286`).
- **The user password is high-entropy**, so its `$6$` sha512 hash is not worth
  attacking. (Alpine's busybox sets `CONFIG_FEATURE_DEFAULT_PASSWD_ALGO=sha512`,
  so there is no DES 8-character truncation to worry about.)
- **No SSH host keys are baked in.** Verified three ways: pmbootstrap 3.11.1
  contains no host-key logic at all; the `openssh-server` apks have no
  `.post-install`; Alpine's `sshd.initd` generates them in `start_pre` via
  `ssh-keygen -A`, guarded on the files not existing. They are generated
  **per device at first boot**.
- **No plaintext password residue.** `_install.py:232-251` writes the password
  to a temp file inside the chroot, pipes it to `chpasswd`, and unlinks it
  before the image copy.

**This is an invariant, not a hope.** `ci/verify-image.sh` asserts it on every
build by read-only loop-mounting the exported image. An intention that isn't
tested is the thing that quietly stops being true in iteration 2.

**What it does not do:** close Experiment 01's repo-visibility gate. That gate
also governs build logs and Actions billing, and iteration 2 reintroduces a
genuinely sensitive value (the Wi-Fi PSK) into the image — the one-pager
explicitly *rejects* moving the PSK out. Artifact visibility is a repo-wide
property, so a decision to go public in iteration 1 would have to be reversed in
iteration 2. Artifacts therefore stay private regardless, as defence in depth,
and this plan does not claim otherwise.

Residual, accepted, worth naming: the SSH key's **comment field** is baked into
`authorized_keys` and printed by `ssh-keygen -l` in the log (fingerprint lines
are not masked). Use a dedicated key with a neutral comment. The installed
**package inventory** is also readable from the image — a CVE roadmap for a 2015
armv7 box. That is the honest cost of a world-readable artifact and another
reason to keep artifacts private.

### 3. Secrets reach the build through `env:`, never `${{ }}` interpolation

Actions echoes a `run:` block's script text into the log *before* executing it,
so an inline `${{ secrets.X }}` puts the rendered value into the log, and any
later transformation of it stops matching the mask. Passing via `env:` keeps it
out of the command text entirely. Corollaries: no `set -x`; write with
`printf '%s\n'`, never `echo` into a traced shell; never pass a secret as a CLI
argument (visible in `ps`); never transform a secret (base64, `cut`, trimming)
because masking matches the exact string; and never use `pull_request_target`,
the one trigger that would hand secrets to fork code if the repo goes public.

### 4. Provenance is recorded so the remaining drift is visible

`build-info.json` in the artifact: pmbootstrap commit and tag, pmaports commit,
channel, device, UI, this repo's SHA, UTC timestamp, sha256 per exported file.
With the channel pinned this is genuine provenance rather than an excuse.

### 5. Four jobs collapse to one; the script stays the pipeline

The experiment's four-job split existed so a stage would fail informatively in
isolation — its own workflow comment flags *"Revisit if this graduates from a
throwaway spike into the real build workflow."* That is now. One job pays setup
once instead of four times. Per-phase attribution is preserved with `::group::`
markers rather than separate VMs.

`ci/build-image.sh` must still run standalone on any Debian/Ubuntu host with no
Actions-specific variables. That convention is why the Stage 2 `/home/builder`
bug could be reproduced and fixed in a plain container.

### 6. Verify values, never exit codes

Experiment 01's sharpest finding was a run that exited 0 having configured
`qemu-amd64` instead of `fairphone-fp2`. Two live instances of that same failure
mode in this iteration:

- **The init-ordering trap — hit for real, not just predicted.** The first
  version of `ci/build-image.sh` wrote the SSH key to `$HOME/.ssh/fp2_authorized.pub`
  in the preflight step, before `init`, despite a comment already warning not to.
  Running it confirmed the warning exactly: `init`'s wizard found the file
  (it matches the default `ssh_key_glob`), asked
  `Copy these public keys to the device? (y/n) [n]:`, and the driver's generic
  handler accepted the default — setting `ssh_keys=False` in the fresh config.
  The build was not actually broken, because the later explicit
  `pmbootstrap config ssh_keys True` overrode that value — but it was correct
  by accident, depending on an override to undo a wrong value rather than never
  producing the wrong value. Fixed by validating the key into a scratch path
  during preflight (keeping the fail-fast property) and only copying it into
  `$HOME/.ssh` after `init` runs. Re-verified: `init` now logs
  `NOTE: No SSH public keys found to copy to the device.` and the prompt never
  fires at all.
- **The empty-secret trap.** `copy_ssh_keys` returns silently when the glob
  matches nothing, logging only `NOTE: Public SSH keys not found`. An unset
  secret therefore produces a **brick that looks like a green build**. Hence the
  fail-fast guard in Task 3 and the image assertion in Task 4.

Also: `ssh_key_glob` defaults to `~/.ssh/*.pub`, which would sweep in any other
public key present on the runner. Set it explicitly, and delete
`ci/stage4-install.sh`'s throwaway `ssh-keygen` rather than carrying it forward.

### 7. Inspect the image by loop-mounting it, never with `pmbootstrap chroot`

`pmbootstrap chroot --image` looks like the right tool and is not:
`pmb/commands/chroot.py` calls `pmb.chroot.init()`, which writes
`/in-pmbootstrap`, overwrites `/etc/resolv.conf` and rewrites
`/etc/apk/repositories` **inside the image** — undoing the cleanups `install`
performs at `_install.py:935-937` and `:203-206`. It mutates the artifact in
order to inspect it.

`pmbootstrap chroot --rootfs` is also wrong: `copy_ssh_keys` writes to
`Chroot.native()/mnt/install/home/<user>/.ssh` (`_install.py:311-321`), the
mounted install blockdevice, and `copy_files_from_chroot` deliberately skips
`home`. The rootfs chroot never has the file, on a perfectly good build.

Correct, in principle: mount partition 2 read-only. The image is plain raw, not
Android-sparse (`img2simg` runs only when `deviceinfo.flash_sparse == "true"`,
which fp2's deviceinfo does not set), and root is `p2` per the real log's
`format /dev/installp2 (pmOS_root, ext4)`. `kpartx`/`util-linux`/`parted` are
already installed by `ci/lib/setup.sh`.

**The originally planned mechanism — `losetup -Pfr` then `mount ${loop}p2` —
does not work reliably, found by hitting it while implementing Task 4, not by
reasoning about it.** Under colima's nested virtualization, `-P` created the
base loop device fine, but the kernel's `p2` partition sub-node was not
reliably openable (`fsconfig() failed: /dev/loop0p2: Can't open blockdev`) —
the exact same class of limitation this doc already documents for
pmbootstrap's own install. `partprobe`, the standard fix for a stale partition
scan, did not help, because the sub-node genuinely couldn't be created, not
merely not-yet-scanned. The actual fix: read partition 2's byte offset and
size directly from the partition table (`parted -s "$img" unit B print`,
already confirmed to have no `sfdisk` fallback needed) and bind a loop device
straight to that byte range with `losetup --offset --sizelimit`, which needs
no partition sub-node to exist at all. Verified against real mounted data
(`authorized_keys`, `/etc/shadow`, `/etc/ssh/` all read correctly) before
`ci/verify-image.sh` was finalized around it.

The same lesson bit `ci/build-image.sh`'s own closing diagnostic, confirming
it is not theoretical: `ls -lL` on the freshly exported symlinks failed to stat
several targets even immediately after a build that had logged `DONE!` for both
`install` and `export` — not fully root-caused, but pmbootstrap's own export
step logs `chroot not initialized! This is a bug!` while re-initialising the
rootfs chroot for `mkinitfs`, which is the likely culprit. Under `set -e` this
turned a genuinely successful build into a reported failure. Fixed by listing
with plain `ls -l` (which never needs to resolve the symlinks) — real target
verification stays where this decision already puts it, in `ci/verify-image.sh`
against the loop-mounted image, not in a closing `ls`.

## Task List

### Phase 0: Close out Experiment 01
- [x] Task 0: Archive the Experiment 01 plan and todo

### Phase 1: One script, one workflow, end to end
- [x] Task 1: Parameterise the init driver and pin the channel — verified in the dev container
- [x] Task 2+3: `ci/build-image.sh` + `.github/workflows/build-image.yml`,
      with the secret architecture built in

  *Deviation from the original split, recorded deliberately:* Task 2 was to use
  a throwaway key first and Task 3 to replace it. That would have meant writing
  `ci/stage4-install.sh`'s throwaway `ssh-keygen` line into the new script — the
  exact line Decision 6 says must not be carried forward — purely in order to
  delete it one task later. Written once, correctly, instead. The local
  fast-loop need it served is covered by an explicitly named opt-in
  (`FP2_ALLOW_THROWAWAY_IDENTITY=1`) that CI cannot reach by accident.

  *Verified end-to-end in `Dockerfile.pmbootstrap-dev`* — not just written.
  Running it surfaced and fixed two real bugs: the init-ordering trap in
  Decision 6 actually fired (fixed by staging the key outside `~/.ssh` until
  after `init`), and the closing `ls -lL` diagnostic could fail after a
  genuinely successful build (fixed to plain `ls -l`; see Decision 7). Also
  reproduced Experiment 01's `/dev/loop0p2` failure twice under colima before a
  clean run went through, confirming it as colima-specific flakiness rather
  than a regression in this script.

### Checkpoint: the pipeline exists — PASSED
- [x] Verified locally end-to-end (colima/`Dockerfile.pmbootstrap-dev`)
- [x] Both repository secrets created (`SSH_PUBLIC_KEY`, `DEVICE_USER_PASSWORD`)
- [x] Dispatched for real on GitHub Actions — run
      [35510817366](https://github.com/wisogetnid/fp2-webserver/actions/runs/35510817366),
      **passed first attempt**: pin holds, ordering fix holds (no SSH-keys prompt
      fired), no `/dev/loop0p2` (confirms that was colima-specific), 206MB
      artifact uploaded, 128s wall-clock (3 billable minutes vs. the
      experiment's ~7 across four jobs), no secret material anywhere in the log

### Phase 2: Make it real
- [x] Task 4: `ci/verify-image.sh` — assert the invariant

  *Verified locally, both directions.* Three real bugs found by running it, not
  by reading the plan: `losetup -P` + `${loop}p2` is unreliable under colima
  (fixed with `losetup --offset`/`--sizelimit`, reading the partition table
  directly via `parted` — see Decision 7 update); the "each exported file must
  be present" requirement was simply wrong (7 of 13 listed export names are
  *permanently* dangling on this device, per `pmbootstrap export`'s own source —
  fixed to require only the combined image, warn on the rest); and
  `readlink -f` under `set -e` silently killed the script with no error message
  the moment it hit a genuinely dangling symlink (fixed to `readlink -m`
  throughout). Confirmed the fingerprint check correctly rejects a mismatched
  key, and confirmed the read-only mount leaves the image byte-identical.

- [x] Task 5: Provenance manifest

  *Verified with two independent local builds, diffed.* All provenance fields
  and the sha256 of `lk2nd.img`/`initramfs`/`vmlinuz`/the device tree blob were
  byte-identical. `fairphone-fp2.img` differed, expectedly (each build bakes a
  fresh random key/password). `boot.img` also differed, **unexpectedly and not
  yet explained** — its declared inputs hashed identically, so whatever
  packages it into the Android bootimg container isn't deterministic for a
  reason not yet identified. Recorded as an open finding rather than chased
  further or hidden: the manifest making this drift *visible* is the point of
  Decision 4, not a guarantee that no drift exists.

### Checkpoint: the image is trustworthy — PASSED
- [x] The key is provably in the image (fingerprint-compared, positive *and*
      negative case confirmed) and the invariant is provably enforced
      (`ci/verify-image.sh`, run for real)
- [x] The build is provably described (`build-info.json`, verified valid and
      mostly — not entirely — deterministic, with the exception named)
- [x] Confirmed for real on GitHub Actions (run
      [35516479808](https://github.com/wisogetnid/fp2-webserver/actions/runs/35516479808)):
      `verify` group passed cleanly (fingerprint match, `root:!`/`$6$`, no host
      keys, all 7 known-conditional exports correctly noted as dangling, took
      well under a second — no colima flakiness at all on the real runner);
      `provenance` wrote a valid, fully-populated `build-info.json`; artifact
      upload went from 6 files to 7 (build-info.json now included); no secret
      material anywhere in the log (`env:` block masked, no raw key body
      found); `$GITHUB_STEP_SUMMARY` confirmed rendering with the flashable
      image's SHA256, checked directly in the Actions UI (not visible in the
      downloaded step-log zip, which is why it needed a separate look)
- [x] **Cross-platform confirmation of the `boot.img` finding:** its sha256 from
      this real run is a *third* distinct value, different from both local
      colima builds — while `lk2nd.img`/`initramfs`/`vmlinuz`/the device tree
      blob hash **identically across all three builds, on two different
      platforms**. This rules out "maybe it's colima" — `boot.img`'s
      non-determinism is a real, reproducible property of the build itself,
      still unexplained

### Phase 3: Retire the spike — DONE
- [x] Task 6: Remove the experiment scripts and workflow, update the docs

  `ci/stage1-smoke.sh` … `ci/stage4-install.sh` and
  `.github/workflows/pmbootstrap-experiment.yml` deleted; `Dockerfile.pmbootstrap-dev`
  and `ci/lib/*` kept. README, the experiment doc, and the MVP doc all updated —
  the experiment doc's artifact-privacy note rewritten to explain that the base
  image now carries no recoverable secret (so that specific note is moot) without
  extending that to the still-pending Wi-Fi PSK question. The baked-key assumption
  in `docs/ideas/fp2-appliance.md` stays deliberately unchecked: the key is
  provably in the image, but nothing has booted yet.

**Iteration 1: all six tasks done.** Checkpoint: Complete (see `tasks/todo.md`)
— awaiting your review before iteration 2 (Wi-Fi PSK, `fp2-server` aport) starts.

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Unset/empty `SSH_PUBLIC_KEY` produces a green build that is a brick | **High** | Fail-fast guard in Task 3 *and* a fingerprint assertion against the built image in Task 4 — the guard alone would not catch a key that fails to copy |
| Secret echoed into a log by a traced shell or `${{ }}` interpolation | High | `env:` only, no `set -x`, `printf` writes, no transformation; Task 3 greps the downloaded log as acceptance |
| Rolling `edge` channel makes builds non-reproducible | High | Task 1 pins and asserts the channel |
| Writing the SSH key before `init` silently disables key copying | High | Ordering fixed and commented in `build-image.sh`; Task 4 catches it if it regresses |
| Verifying the image with `pmbootstrap chroot` corrupts it | Medium | Read-only loop mount only; written into Decision 7 so it isn't rediscovered |
| Discarded password removes all root access | Medium | **Open decision — see below.** Whichever way it goes, it is recorded as a chosen trade-off, not a hardware property |
| No job timeout — a `getpass` loop burns 6h of billable minutes | Medium | `timeout-minutes: 30`; the real build is ~2.5 min |
| `ci/lib/setup.sh` is not idempotent (`git clone` into an existing dir) | Low | Harmless across fresh VMs; becomes live the moment caching is added to the single job. Guard it in Task 2 |
| Artifact uploads the rootfs roughly twice (full image + split boot/root) | Low | Upload only what `fastboot` needs; publish sha256 to the step summary |
| Runner image stops auto-registering qemu binfmt | Low | `binfmt_misc` diagnostic retained from Stage 1; `docker/setup-qemu-action` is the known fix |

## Decisions Taken

1. **Password provenance: a secret, not a discarded value.** `pmbootstrap
   install --password` is mandatory — omitting it drops into a `getpass` loop
   that never terminates without a TTY (`pmb/commands/install.py:100-108`). The
   *provenance* of the value was the real choice, and it is not only about
   secrets: `postmarketos-base-sudo` ships `%wheel ALL=(ALL) ALL` with **no
   `NOPASSWD`**, and root is locked. A password nobody knows would therefore
   mean no `sudo`, no `apk add`, no `rc-service restart`, and no serial or
   framebuffer console (the FP2 has both — `deviceinfo_getty="ttyMSM0;115200"`),
   leaving reflash as the only recovery.

   **Decided:** generate 32 random bytes once, offline; keep them in a password
   manager and a copy in `secrets.DEVICE_USER_PASSWORD`. The image's `$6$` hash
   is equally unattackable, but every recovery path stays open. Note that
   Actions secrets are write-only — the password manager is the source of truth,
   not the GitHub UI.

2. **Trigger: `workflow_dispatch` only** until the pipeline has proven stable
   over a few runs. The `concurrency` group and job timeout are already in place
   so adding `push` later is just a `paths:` filter.

## Open Questions

1. ~~**Neither secret exists yet.**~~ **Resolved:** both
   `secrets.SSH_PUBLIC_KEY` and `secrets.DEVICE_USER_PASSWORD` have been
   created and confirmed working across two real dispatches (runs
   [35510817366](https://github.com/wisogetnid/fp2-webserver/actions/runs/35510817366)
   and
   [35516479808](https://github.com/wisogetnid/fp2-webserver/actions/runs/35516479808)),
   both green.
2. ~~**Deferred to iteration 2, flagged now because it is load-bearing:** it is
   unresolved whether a `UI=none` image has `nftables` at all.~~ **Resolved:**
   neither `nftables` nor any Wi-Fi backend is installed on a `UI=none` build.
   Confirmed by reading the pmaports source at the pinned `v26.06` channel
   directly (not by inspecting a built image or trusting pmbootstrap's
   install-time banner):

   - `nftables` and every Wi-Fi backend option (`wpa_supplicant`, `iwd`,
     `networkmanager`) are depends/subpackages of `main/postmarketos-base-ui`
     only — the package every `postmarketos-ui-*` metapackage pulls in, and
     which `UI=none` never installs.
   - `main/postmarketos-base`'s own depends (what `UI=none` actually gets) are
     just `busybox, devicepkg-utils, eudev, merge-usr, mount, musl-utils,
     openssh-server-pam, postmarketos-keys, postmarketos-ramdisk,
     postmarketos-zram, sudo-virt, umount, util-linux-login` — no networking,
     no firewall.
   - `postmarketos-base`'s `postmarketos-base-nftables` subpackage is glue
     config only (`install_if="postmarketos-base=... nftables"`) — it activates
     if nftables is already present, it doesn't pull nftables in itself. The
     unconditional firewall banner during `pmbootstrap install` is print-time
     noise, not evidence the package landed.
   - `device/testing/device-fairphone-fp2`'s own depends are firmware/kernel/
     mesa/mkbootimg/modem packages only — no networking either.

   **Answer, concretely:** no firewall present (consistent with
   `docs/ideas/fp2-appliance.md`'s isolated-IoT-SSID model — nothing to punch a
   hole in), and nothing manages Wi-Fi out of the box. The `fp2-server` aport
   must bring its own Wi-Fi stack explicitly. The lightest option, mirroring how
   `postmarketos-base-ui` itself wires its `wpa_supplicant` subpackage: depend on
   `wpa_supplicant wpa_supplicant-openrc`, ship `/etc/conf.d/wpa_supplicant`
   containing `wpa_supplicant_args="-Dnl80211,wext"`, a post-install running
   `rc-update add wpa_supplicant default`, and the PSK-bearing config at
   `/etc/wpa_supplicant/wpa_supplicant.conf` — skipping `networkmanager`
   entirely (it pulls in dbus, dnsmasq, elogind, modemmanager — unneeded
   overhead for a single-purpose headless appliance). If nftables is added later
   as defence-in-depth, it ships default-deny, so the aport would then need its
   own explicit allow rule for port 80 (and 22, since sshd's port isn't open by
   default either at that point).
