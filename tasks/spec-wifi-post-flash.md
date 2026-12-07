# Spec: Wi-Fi as a post-flash step, not a baked-in secret

Status: **draft — awaiting review.** No code until approved.

## Objective

Today the Wi-Fi SSID/PSK come from GitHub Actions secrets (`WIFI_SSID`,
`WIFI_PSK`) and `ci/build-image.sh` bakes them into the image's
`/etc/wpa_supplicant/wpa_supplicant.conf`. Every image therefore carries a
credential, and changing networks means rebuilding.

Move Wi-Fi setup out of the build entirely:

- **The image carries no Wi-Fi credential, ever.** No CI secret, no build
  step, no placeholder that a build could fill in. This is part of the goal,
  not a side effect: it is the route to a build artifact that could be public
  (`docs/ideas/fp2-appliance.md`, open question on USB networking).
- **Wi-Fi is configured by hand after flashing**, over SSH via USB networking
  (`user@172.16.42.1` — confirmed working on this FP2), with one command from
  the Mac.
- **The config lives on the phone's root filesystem** and survives reboots.
  It does *not* survive a reflash (`flash:rootfs` overwrites `userdata`) —
  accepted; the step is repeated after each flash.
- **One network at a time.** Setting Wi-Fi replaces whatever was configured.

User: Tobias, flashing and operating a single FP2.

This reverses the rejected idea "Moving the Wi-Fi PSK out of the image" in
`docs/ideas/fp2-appliance.md`; that doc is updated as part of this work.

### Non-goals

- Multiple saved networks, roaming, or a UI for scanning.
- Surviving a reflash (would need the config off `userdata`, e.g. microSD).
- The SSH public key and user password: they stay build-time CI secrets as
  today. Only Wi-Fi moves.
- Re-enabling content-sync at boot (removed separately, stays manual).

## Assumptions — correct any of these

1. **The PSK is derived on the Mac**, not on the phone: `wifi:set` derives the
   256-bit key (same PBKDF2 as `wifi:psk` today) and only the derived key is
   sent. The raw passphrase never reaches the device.
2. **The package stops shipping `wpa_supplicant.conf`** (and
   `wpa_supplicant.conf.template` is deleted). Only the helper creates that
   file, so no package — cached `.apk` or otherwise — ever owns a file that
   holds a secret.
3. **The SSID is written hex-encoded** (`ssid=<hex>`, a format wpa_supplicant
   supports natively), so arbitrary SSID bytes — quotes, backslashes,
   newlines — need no escaping anywhere. Same for the transport: `wifi:set`
   sends `ssid_hex=` and `psk=` lines, both pure hex.
4. **Applied live, no reboot:** the helper runs `ifdown wlan0; ifup wlan0`
   after writing the config.
5. **The passphrase is prompted, hidden** (`read -s`), never a command-line
   argument — so it stays out of shell history and process lists on the Mac.
6. **`wifi:psk` and its test are folded into `wifi:set`**: with the GitHub
   secrets gone, there is nothing left to paste a derived key into. The
   IEEE/password test vector moves to the new derivation code.
7. **`wifi-escape.sh` and its test are deleted** — nothing substitutes into a
   file with sed any more.

## Design

### On the device: `fp2-wifi` (new, `aports/fp2-server/fp2-wifi.sh` → `/usr/bin/fp2-wifi`)

Runs as root (via sudo). Reads exactly two lines from **stdin** — never argv,
which sudo logs and `ps` shows:

```
ssid_hex=<2..64 hex chars, even length>
psk=<64 hex chars>
```

1. Validates both; on any error exits non-zero **without touching the
   existing config**.
2. Writes the full config to a temp file in `/etc/wpa_supplicant/`, mode
   600, then `mv`s it over `wpa_supplicant.conf` (atomic replace — a power
   cut leaves either the old or the new file, never half of one):
   ```
   ctrl_interface=/var/run/wpa_supplicant
   update_config=0

   network={
   	ssid=<hex>
   	psk=<hex>
   	scan_ssid=1
   }
   ```
3. `ifdown wlan0; ifup wlan0`, then reports whether wlan0 got an IPv4
   address (value, not exit code).

Test overrides, following `content-sync.sh`'s `CONTENT_SYNC_CONFD` pattern:
`FP2_WIFI_CONF` (config path) and `FP2_WIFI_IFRESTART` (command used instead
of ifdown/ifup), so `ci/tests/` can exercise it on macOS.

### On the device: `wlan0-hooks.sh pre-up` guard

If `wpa_supplicant.conf` is missing or has no `network=` block, log
`netdiag: wlan0 pre-up: no Wi-Fi configured, skipping` and exit 0 without
starting wpa_supplicant.

### On the Mac: `mise run wifi:set <ssid> [target=user@172.16.42.1]`

1. Prompts (hidden) for the passphrase and the device user's sudo password.
2. Derives the PSK, hex-encodes the SSID (python3, as `wifi:psk` does today).
3. Pipes the sudo password plus the two lines to
   `ssh <target> 'sudo -S -p "" fp2-wifi'`.
4. Prints the helper's result. `target` can be `user@fairphone-fp2.local` to
   switch networks later over the current Wi-Fi (the connection drops when
   the network changes — expected).

### Removed

- `ci/build-image.sh`: "Wi-Fi PSK" preflight block and the substitution half
  of the `wifi` group (the apk-repositories cleanup and `pmbootstrap
  shutdown` stay; the group is renamed).
- `.github/workflows/build-image.yml`: `FP2_WIFI_PSK`/`FP2_WIFI_SSID` env and
  their comments; the artifact comment about the PSK.
- `aports/fp2-server/wpa_supplicant.conf.template` (+ its `source=`,
  `install` line and checksum in `APKBUILD`; `pkgrel` bump).
- `ci/lib/wifi-escape.sh`, `ci/tests/wifi-escape.test.sh`,
  `ci/tests/wifi-psk-task.test.sh`, `mise.toml`'s `wifi:psk`.
- **Manual, by Tobias:** delete the `WIFI_SSID` and `WIFI_PSK` repository
  secrets in GitHub.

### Changed

- `ci/verify-image.sh`: replaces `wifi_expected` with an unconditional
  assertion — `/etc/wpa_supplicant/wpa_supplicant.conf` does not exist in the
  image, and no file under `/etc` contains a `psk=` line.
- `README.md`: new "Set up Wi-Fi" step between flashing and validating.
- `docs/ideas/fp2-appliance.md`: reverse the rejected-idea bullet with the
  reason; resolve the USB-networking open question; adjust the secrets bullet.

## Commands

```
Test (local, no device):  mise run test
Build:                    GitHub Actions "build fp2 base image" (workflow_dispatch)
Flash:                    mise run flash:rootfs
Set Wi-Fi:                mise run wifi:set <ssid> [user@172.16.42.1]
```

## Project structure

```
aports/fp2-server/   package sources (fp2-wifi.sh new, template removed)
ci/                  build + verify scripts
ci/tests/            bash tests, run by ci/tests/run.sh (fp2-wifi.test.sh, wifi-set-task.test.sh new)
mise.toml            Mac-side task definitions (wifi:set new, wifi:psk removed)
scripts/             bodies of the longer mise tasks (wifi-set.sh, content-push.sh)
docs/ideas/          design rationale (fp2-appliance.md updated)
```

## Code style

Match the existing scripts: POSIX `sh` on the device (busybox), `set -eu`,
header comment explaining *why*, test overrides via env vars, "verify values,
not exit codes". Tests use `ci/tests/lib/assert.sh` and fake commands first on
`PATH` (see `content-push-task.test.sh`).

## Testing strategy

**Automated (`mise run test`, macOS, no device):**

- `fp2-wifi.test.sh`: valid input → config written with hex SSID/PSK, mode
  600, restart command called once; existing config fully replaced (only one
  `network=` block); each invalid input (non-hex, odd length, SSID > 32 bytes,
  PSK ≠ 64 hex, missing line, extra junk) → non-zero exit, existing config
  byte-identical, restart not called.
- `wifi-set-task.test.sh`: IEEE/password test vector produces
  `psk=f42c6fc5…a12e`; SSID with `"`, `\`, space and non-ASCII round-trips
  through hex; fake `ssh` receives no passphrase on argv or stdin, only the
  derived key.
- `wlan0-hooks` guard: missing/empty config → exits 0, wpa_supplicant not
  invoked (fake on `PATH`).

**CI (`ci/verify-image.sh`):** no Wi-Fi config and no `psk=` in the built
image.

**On hardware (manual, the real acceptance):** see Success criteria 1–4.

## Boundaries

- **Always:** keep secrets out of argv, logs and the repo; atomic config
  writes; run `mise run test` before handing over; show diffs to config/CI
  files.
- **Ask first:** any sudoers change (e.g. a `NOPASSWD` rule), adding packages
  to `depends`, anything touching the SSH key/password secrets.
- **Never:** commit or push (Tobias commits); write a Wi-Fi credential into the
  image, a package, or a CI log; delete the GitHub secrets (Tobias does).

## Success criteria

1. A freshly flashed image with no Wi-Fi config reaches the login prompt with
   no Wi-Fi-related delay beyond the 20s wpa_supplicant bound — ideally none,
   given the pre-up guard. *(hardware)*
2. Right after flashing, `mise run wifi:set <ssid>` over USB gets wlan0 an
   IPv4 address without a reboot, and `ping fairphone-fp2.local` works.
   *(hardware)*
3. After a reboot the phone rejoins Wi-Fi with no further action. *(hardware)*
4. Running `wifi:set` with a different network replaces the old one;
   `wpa_supplicant.conf` contains exactly one `network=` block. *(hardware)*
5. CI builds with `WIFI_SSID`/`WIFI_PSK` deleted, and `verify-image.sh`
   asserts the image has no Wi-Fi credential.
6. `mise run test` passes; nothing in the repo references `WIFI_PSK`,
   `WIFI_SSID` or `PLACEHOLDER` any more.

## Open questions

1. **`sudo -S` with extra stdin.** The design pipes the sudo password and
   then the two config lines through one stdin. That relies on sudo reading
   only the password line and leaving the rest for `fp2-wifi` — plausible,
   not verified on this device. If it doesn't hold, the fallback is a sudoers
   rule allowing `user` to run exactly `/usr/bin/fp2-wifi` without a password
   (an "ask first" change).
2. **DHCP on an unassociated wlan0 at boot.** `use dhcp` still runs on every
   boot. Whether ifupdown-ng's udhcpc backgrounds or makes boot wait without a
   lease is only answerable on hardware — it's what success criterion 1
   checks. If it waits, the fix is likely `auto wlan0` → started by the helper
   only, or a udhcpc option; decided once observed.
