# Todo: Wi-Fi as a post-flash step

Spec: `tasks/spec-wifi-post-flash.md` · Plan: `tasks/plan.md`

Standing rules for every task: `mise run test` passes before handing over;
no credential in argv, logs, the repo or the image; Tobias commits; changed
`aports/fp2-server` sources get their `sha512sums` regenerated and `pkgrel`
bumped (once per task that touches the package).

---

## Task 1: Spike — sudo `-S` stdin passthrough, and boot without Wi-Fi config

**Description:** Answer the spec's two open questions on the currently
flashed phone, over USB-SSH, with no rebuild. Manual; Tobias runs it, Claude
prepares the exact commands and records the results here.

**Acceptance criteria:**
- [x] Known whether `printf '%s\nline1\nline2\n' "$pw" | ssh user@172.16.42.1 'sudo -S -p "" sh -c "cat"'`
      prints exactly `line1` and `line2` (sudo read only the password line)
- [x] Known how long boot takes to the login prompt with
      `/etc/wpa_supplicant/wpa_supplicant.conf` moved aside, vs. with it
      (watch tty1 `netdiag:` timestamps and udhcpc output)
- [x] USB-SSH reaches the phone in that no-config boot; the config is
      restored afterwards (over USB)

**Verification:**
- [x] Results (pass/fail, timings, what udhcpc did) written under this task
- [x] If sudo `-S` fails → stop and ask Tobias about the sudoers fallback before Task 3 — not needed

**Results (2026-12-07):**
- sudo `-S`: **PASS** on the current phone over USB — printed exactly `line1`,
  `line2`; sudo consumed only the password line. No sudoers change needed.
- No-config boot (current phone, config moved aside): **USB-SSH reachable**;
  all default-runlevel services started (`content-sync` stopped - expected,
  empty `CONTENT_URL`); no `wpa_supplicant` running. udhcpc runs as
  `/sbin/udhcpc -b -R -p /var/run/udhcpc.wlan0.pid -i wlan0 -x hostname:fairphone-fp2`
  — `-b` = background if no lease, so **DHCP cannot block boot**; it just
  keeps retrying in the background (fp2-wifi's `ifdown` stops it). Uptime at
  first SSH: 154s (includes time to log in - not a precise boot time).
- Boot time to the login prompt: **same with and without the config** (Tobias,
  by observation). Config restored afterwards; phone boots and rejoins Wi-Fi.
- Conclusion: no boot fix needed in Task 5 beyond the planned pre-up guard.
- [x] If boot waits on DHCP → fix noted as an extra acceptance criterion on Task 5

**Dependencies:** None
**Files likely touched:** `tasks/todo.md` (results only)
**Estimated scope:** XS

---

## Task 2: `fp2-wifi` on-device helper + tests

**Description:** New `aports/fp2-server/fp2-wifi.sh` (POSIX sh, busybox).
Reads `ssid_hex=` and `psk=` from stdin, validates, writes the full
`wpa_supplicant.conf` to a temp file in the same directory (mode 600) and
`mv`s it into place, then restarts wlan0 and reports whether it has an IPv4
address. Env overrides for tests: `FP2_WIFI_CONF`, `FP2_WIFI_IFRESTART`.
Not yet installed by the package (Task 5).

**Acceptance criteria:**
- [x] Valid input → config contains exactly one `network=` block with
      `ssid=<hex>`, `psk=<hex>`, `scan_ssid=1`; mode 600; restart called once
- [x] Any invalid input (non-hex, odd-length or >64-char SSID hex, PSK not 64
      hex, missing line, extra key) → non-zero exit, existing config
      byte-identical, restart not called
- [x] No input value is ever printed (only "configured ssid (N bytes)"-style output)

**Verification:**
- [x] `bash ci/tests/fp2-wifi.test.sh` and `mise run test` pass
- [x] `sh -n` / busybox-compatible constructs only (no bashisms) - checked
      under macOS `sh` only; no busybox/shellcheck locally, so Task 6 is its
      first real busybox run

**Dependencies:** None (Task 1 doesn't change the stdin format)
**Files likely touched:** `aports/fp2-server/fp2-wifi.sh`, `ci/tests/fp2-wifi.test.sh`
**Estimated scope:** S

---

## Task 3: `mise run wifi:set` + tests; retire `wifi:psk`

**Description:** New mise task `wifi:set <ssid> [target=user@172.16.42.1]`.
Prompts (no echo) for the Wi-Fi passphrase and the device sudo password,
derives the PSK and hex-encodes the SSID with python3, and pipes
`<sudo pw>\nssid_hex=…\npsk=…\n` to `ssh <target> 'sudo -S -p "" fp2-wifi'`.
Prompts fall back to plain stdin reads when stdin isn't a TTY (for tests).
Removes `wifi:psk` and `ci/tests/wifi-psk-task.test.sh`; the IEEE/password
vector moves into the new test.

**Acceptance criteria:**
- [x] IEEE/password vector → fake `ssh` receives `psk=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e`
- [x] An SSID containing `"`, `\`, a space and non-ASCII arrives as the
      correct hex; the raw passphrase appears in neither ssh's argv nor its stdin
- [x] Empty SSID or passphrase → refused before ssh is called

**Verification:**
- [x] `bash ci/tests/wifi-set-task.test.sh` and `mise run test` pass
- [x] `grep -rn 'wifi:psk' mise.toml ci/tests` finds nothing (`ci/build-image.sh`'s
      preflight still mentions it - removed with that block in Task 4)

**Added after Task 1 (Tobias, 2026-12-07):** the phone gets new SSH host keys
on every flash, so ssh to the USB address fails with "REMOTE HOST
IDENTIFICATION HAS CHANGED". Decision: for `172.16.42.1` only, `wifi:set`
runs `ssh-keygen -R 172.16.42.1` and connects with
`StrictHostKeyChecking=accept-new` — trusting the USB cable, no fingerprint
check (the phone's screen is too small to read one). Other targets keep
strict checking. Covered by `ci/tests/wifi-set-task.test.sh`.

**Dependencies:** Task 2 (stdin contract), Task 1 (sudo `-S` confirmed — else ask first)
**Files likely touched:** `mise.toml`, `ci/tests/wifi-set-task.test.sh`, `ci/tests/wifi-psk-task.test.sh` (deleted)
**Estimated scope:** S

---

## Checkpoint: the tool exists
- [x] `mise run test` passes (7 test files)
- [ ] Tobias reviews Tasks 2–3 (helper + mise task diffs)

---

## Task 4: CI stops injecting Wi-Fi credentials

**Description:** Remove the "Wi-Fi PSK" preflight block and the substitution
half of the `wifi` group from `ci/build-image.sh` (keep the
`/etc/apk/repositories` cleanup and `pmbootstrap shutdown`; rename the
group). Drop `FP2_WIFI_*` env and comments from the workflow. Delete
`ci/lib/wifi-escape.sh` and its test. In `ci/verify-image.sh`, drop the
`wifi_expected` branch (the image still ships the placeholder template until
Task 5).

**Done beyond plan:** `verify-image.sh` already asserts no `psk=` line under
`/etc` (tolerating only the literal placeholder until Task 5 removes it), so
the credential-free guarantee is enforced from this build on. The six other
tests' "see wifi-escape.test.sh" mktemp comments were inlined.

**Acceptance criteria:**
- [x] Neither `ci/build-image.sh` nor the workflow references `FP2_WIFI_*`,
      `WIFI_SSID` or `WIFI_PSK`
- [x] `ci/lib/wifi-escape.sh` and `ci/tests/wifi-escape.test.sh` are gone
- [ ] A CI build is green with the `WIFI_SSID`/`WIFI_PSK` secrets deleted

**Verification:**
- [x] `bash -n ci/build-image.sh ci/verify-image.sh`; `mise run test` passes
- [ ] Manual (Tobias): delete the two repo secrets, dispatch the workflow, build green

**Dependencies:** None (independent of 2–3; must land before Task 5)
**Files likely touched:** `ci/build-image.sh`, `.github/workflows/build-image.yml`, `ci/verify-image.sh`, `ci/lib/wifi-escape.sh` (deleted), `ci/tests/wifi-escape.test.sh` (deleted)
**Estimated scope:** M

---

## Task 5: Package ships the helper, not the config

**Description:** In `aports/fp2-server`: install `fp2-wifi.sh` as
`/usr/bin/fp2-wifi`; delete `wpa_supplicant.conf.template` and its
`source=`/`install`/checksum lines; add the pre-up guard to `wlan0-hooks.sh`
(no config or no `network=` → log and exit 0 without starting
wpa_supplicant), with `FP2_WIFI_CONF`-style override for testing. In
`ci/verify-image.sh`, assert the image has no `wpa_supplicant.conf` and no
`psk=` line anywhere under `/etc`. Plus any boot fix Task 1 called for.

**Acceptance criteria:**
- [ ] Built image: `/usr/bin/fp2-wifi` present and executable;
      (asserted by `verify-image.sh` - ticks with the first green CI build)
      `/etc/wpa_supplicant/wpa_supplicant.conf` absent
- [x] Guard: missing/empty/no-`network=` config → exit 0, wpa_supplicant
      not invoked (fake on `PATH`)
- [x] `verify-image.sh` fails the build if a `psk=` line appears under `/etc`

**Verification:**
- [x] `bash ci/tests/wlan0-hooks.test.sh` and `mise run test` pass
- [x] All `sha512sums` match their files; `pkgrel` bumped
- [ ] CI build green; verify step logs the new assertion

**Dependencies:** Tasks 1, 2, 4
**Files likely touched:** `aports/fp2-server/APKBUILD`, `aports/fp2-server/wlan0-hooks.sh`, `aports/fp2-server/wpa_supplicant.conf.template` (deleted), `ci/verify-image.sh`, `ci/tests/wlan0-hooks.test.sh`
**Estimated scope:** M

---

## Checkpoint: credential-free image
- [ ] CI green with the Wi-Fi secrets deleted
- [ ] `verify-image.sh` asserts no Wi-Fi credential in the image
- [ ] Tobias reviews Tasks 4–5 before flashing

---

## Task 6: Hardware acceptance (manual)

**Description:** Flash the Task 5 build and walk through spec success
criteria 1–4. Tobias runs it; results recorded here.

**Acceptance criteria:**
- [x] (SC1) Fresh flash reaches the login prompt with no Wi-Fi delay beyond the spike's baseline
- [x] (SC2) `mise run wifi:set <ssid>` over USB → wlan0 has an IPv4 address,
      `ping fairphone-fp2.local` works, no reboot
- [x] (SC3) After `reboot`, Wi-Fi comes back on its own
- [ ] (SC4) `wifi:set` with a second network replaces the first; the config has exactly one `network=` block

**Results (2026-12-08, image from `b897c0e`, flashed with fastboot 35.0.2):**
- SC1: **PASS** — booted to the login prompt normally; over USB,
  `/usr/bin/fp2-wifi` present (755) and `/etc/wpa_supplicant/` holds no
  `wpa_supplicant.conf` (only the package's `wpa_cli.sh`).
- SC2: **PASS** — `wifi:set` over USB accepted the new host key
  automatically, `sudo -S` + stdin worked, config replaced, udhcpc got a
  lease and fp2-wifi reported `wlan0 is up: <ip>/24`. No reboot.
  (A first run with a bogus SSID correctly ended without a lease.)
- Found: a bare `ssh` after the flash still hits "REMOTE HOST IDENTIFICATION
  HAS CHANGED" for both `172.16.42.1` and `fairphone-fp2.local` (only
  `wifi:set` clears the USB one). Follow-up: also clear the `.local` entry.
- SC2 (cont.): `ping`/`ssh fairphone-fp2.local` work over Wi-Fi via mDNS; the
  `.local` host key matches the one accepted over USB (same fingerprint).
- SC3: **PASS** — after `reboot`, wpa_supplicant (started by the pre-up
  hook from fp2-wifi's config) associated and udhcpc got the same lease back
  with no action. But slowly: no IPv4 at uptime 57s (mDNS/SSH still worked
  over IPv6 SLAAC), IPv4 present at 100s. Likely cause: udhcpc's first 3
  discovers go out before association completes, then `-b` backgrounds it
  and the retry comes ~20s later. Possible follow-up (not required by the
  spec): have pre-up wait briefly for association, or tune udhcpc retries.
- SC4: **FAIL → fixed in code, re-test pending.** Re-running `wifi:set` while
  Wi-Fi was already up wrote the new config but never applied it. Evidence
  (over USB): the file held the new SSID; the running wpa_supplicant (same
  PID across runs) still had an older, mistyped SSID and sat in `SCANNING`;
  `/run/wpa_supplicant.wlan0.pid` was gone; `ifdown wlan0` returned 0 and
  the process survived. Cause: a second wpa_supplicant that failed to start
  (control socket taken) deletes the pidfile on exit; post-down only killed
  via the pidfile, so from then on nothing stopped the old instance.
  Fix (`wlan0-hooks.sh`, pkgrel 12): stop via `wpa_cli terminate`, then
  `pkill -f` by command line - never pidfile-only - in post-down AND before
  every pre-up start. Regression test in `ci/tests/wlan0-hooks.test.sh`
  (fails on the old post-down). Also: fp2-wifi's "no IPv4" error now prints
  wpa_state with a hint (not found → SSID typo; handshake → passphrase).

**Verification:**
- [ ] Each criterion's observed result written under this task
- [ ] Any failure → back to the owning task (debugging skill), not patched ad hoc

**Dependencies:** Tasks 3, 5
**Files likely touched:** `tasks/todo.md` (results only)
**Estimated scope:** XS

---

## Task 7: Docs

**Description:** README: new "Set up Wi-Fi" step between "Flashing" and
"Validating a flash", and drop the Wi-Fi-secrets mentions.
`docs/ideas/fp2-appliance.md`: reverse the "Moving the Wi-Fi PSK out of the
image" rejected idea with the reason, resolve the USB-networking open
question, adjust the secrets-handling bullet. Mark the spec as implemented.

**Acceptance criteria:**
- [ ] README's flash → Wi-Fi → validate sequence works as written for someone following it cold
- [ ] `fp2-appliance.md` no longer claims the PSK lives in the image or comes from a CI secret
- [ ] Final-checkpoint grep finds nothing

**Verification:**
- [ ] Tobias reads the README section
- [ ] `grep -rnE 'WIFI_PSK|WIFI_SSID|PLACEHOLDER|wifi:psk|wifi-escape' --exclude-dir=.git --exclude-dir=archive --exclude-dir=experiments .` is empty

**Dependencies:** Task 6 (document what was actually observed)
**Files likely touched:** `README.md`, `docs/ideas/fp2-appliance.md`, `tasks/spec-wifi-post-flash.md`
**Estimated scope:** S

---

## Checkpoint: Complete
- [ ] All six spec success criteria met (SC5 at the Task 5 checkpoint, SC6 here)
- [ ] Tobias reviews and commits
