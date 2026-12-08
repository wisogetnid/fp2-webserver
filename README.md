# FP2 Webserver

Declarative postmarketOS appliance build setup and tooling for Fairphone 2.

## Prerequisites

- [mise-en-place](https://mise.jdx.dev/) (runtime and tool manager)
- [Homebrew](https://brew.sh/) (macOS)

### Install mise

If `mise` is not installed on your system:

```bash
brew install mise
```

Activate mise in your shell (e.g., in `~/.zshrc`):

```bash
echo 'eval "$(mise activate zsh)"' >> ~/.zshrc
```

## Setup & Tooling

1. **Install Node.js and npm via mise**:

   ```bash
   mise install
   ```

2. **Download Agent Skills**:

   Use the configured mise task to add skills from `addyosmani/agent-skills`:

   ```bash
   mise run skills:add
   ```

   Alternatively, execute directly with `mise exec`:

   ```bash
   mise exec -- npx skills add addyosmani/agent-skills
   ```

## Flashing a Device

After a GitHub Actions run of
[`.github/workflows/build-image.yml`](./.github/workflows/build-image.yml)
finishes, download its `fairphone-fp2-image` artifact and unzip it into
`export/` at the repo root (the default directory the flash tasks below look
in).

Flashing needs `fastboot`, not `pmbootstrap`. mise installs a pinned
version (platform-tools 35.0.2, see `mise.toml`) and the flash tasks use it:

```bash
mise install
```

Don't flash with a newer Homebrew `fastboot`: 37.0.3 stalls forever on
"Fetching super (offset=0, size=100000)" because lk2nd doesn't support the
`fetch` command it sends first.

`fastboot` runs natively on macOS over USB, so no Linux VM or Docker
container is needed for this part, even though `pmbootstrap` itself only
runs on Linux.

Put the phone into fastboot mode (hold **Volume Down** while powering on —
the notification LED blinks blue), connect it via USB, then:

```bash
mise run flash:lk2nd    # one-time: flash lk2nd, the secondary bootloader
mise run flash:rootfs   # every build: flash the image, then reboot
```

Skip `flash:lk2nd` if lk2nd is already installed on the device. Both tasks
accept an optional path argument if the artifact isn't in `export/`, e.g.
`mise run flash:rootfs path/to/export`. See `mise.toml`'s own comments for
why these are plain `fastboot flash` commands rather than
`pmbootstrap flasher` invocations, and why `boot.img` must never be flashed
separately.

### Validating a flash

`flash:rootfs` reboots the phone on its own — give it a minute or so for
first boot (kernel → initramfs → OpenRC → Wi-Fi association → DHCP) before
expecting to reach it.

1. **Check it's on the network**: `ping fairphone-fp2.local`. The device
   announces itself over mDNS/Avahi once booted and connected to Wi-Fi — if
   this never resolves, check your router's DHCP client list for an unknown
   device (tells you whether it booted at all, even if Avahi/Wi-Fi didn't
   come up), or use a serial console on `ttyMSM0` (115200 baud) for the most
   direct view of what happened during boot.
2. **SSH in**, using the private key paired with the `SSH_PUBLIC_KEY` secret
   baked into the image — there's no password login:
   ```bash
   ssh user@fairphone-fp2.local
   ```
3. **Confirm services are up**:
   ```bash
   rc-status
   ```
   `sshd`, `nginx`, `wpa_supplicant`, `avahi`, `chrony`, and `dcron` should
   all show as started. `content-sync` isn't listed: it's not enabled at
   boot for now — see "Updating Content" below.
4. **Confirm Wi-Fi actually associated** (the one thing nothing before a
   real boot could verify):
   ```bash
   iw dev wlan0 link
   ip addr show wlan0
   ```
5. **Check the appliance is actually serving something**:
   ```bash
   curl http://fairphone-fp2.local/status.json
   ```

## Updating Content

The appliance pulls site content from a tarball URL you control, fetched
conditionally via ETag so an unchanged tarball costs no writes — see
`aports/fp2-server/content-sync.sh`. The same script is installed as both
the `content-sync` OpenRC service and `fp2-sync`, the on-demand publish
command run over SSH, so behaviour never drifts between the two.

**Manual only for now:** `content-sync` is shipped but not enabled at boot,
so nothing fetches content on its own. Publish with
`mise run content:push <tarball>`, or run `sudo fp2-sync` (or
`sudo rc-service content-sync start`, which first waits for clock sync) on
the device. To bring back the boot-time pull, re-add
`rc-update -q add content-sync default` to
`aports/fp2-server/fp2-server.post-install` and drop the matching check in
`ci/verify-image.sh`.

**Not yet wired through the build pipeline or GitHub secrets** (unlike the
Wi-Fi SSID/PSK): `CONTENT_URL` ships empty in
`aports/fp2-server/content-sync.confd`, so it's currently a one-time manual
step per device:

```bash
ssh user@fairphone-fp2.local
sudo vi /etc/conf.d/content-sync
# set: CONTENT_URL="https://raw.githubusercontent.com/<you>/<content-repo>/<branch>/site.tar.gz"
```

To publish an update after that:

1. Push the new tarball to wherever `CONTENT_URL` points (e.g. `git push` to
   the content repo, if serving it via a raw GitHub URL).
2. Pull it onto the device immediately:
   ```bash
   ssh user@fairphone-fp2.local fp2-sync
   ```

Check what's live via `curl http://fairphone-fp2.local/status.json` —
`content_etag` reflects the last successfully synced version.

## Project Overview & Deployment

The appliance direction and its rationale live in
[`docs/ideas/fp2-appliance.md`](./docs/ideas/fp2-appliance.md) — a CI-baked,
immutable `fairphone-fp2` image with LAN-only SSH access, no secret ever
committed to the repo, and content that arrives on its own rather than being
baked into the image.

That direction rested on one bet: whether `pmbootstrap` could be driven fully
non-interactively in GitHub Actions at all. That bet paid off — see
[`docs/experiments/01-pmbootstrap-in-ci.md`](./docs/experiments/01-pmbootstrap-in-ci.md)
for the writeup — and the real pipeline now lives in
[`ci/build-image.sh`](./ci/build-image.sh) and
[`.github/workflows/build-image.yml`](./.github/workflows/build-image.yml).
Current progress and the task-by-task plan are tracked in
[`tasks/plan.md`](./tasks/plan.md) and [`tasks/todo.md`](./tasks/todo.md).
