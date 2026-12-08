# FP2 Webserver

Declarative postmarketOS appliance build setup and tooling for Fairphone 2.

## Project Overview

The appliance direction and its rationale live in
[`docs/ideas/fp2-appliance.md`](./docs/ideas/fp2-appliance.md) — a CI-baked,
immutable `fairphone-fp2` image with LAN-only SSH access, no secret ever
committed to the repo, and content that arrives on its own rather than being
baked into the image.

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

1. **Install the pinned tools** (Node.js, npm, `fastboot`) via mise:

   ```bash
   mise install
   ```

2. **Download Agent Skills** from `addyosmani/agent-skills`:

   ```bash
   mise run skills:add
   ```

   or directly: `mise exec -- npx skills add addyosmani/agent-skills`.

## Flashing a Device

After a GitHub Actions run of
[`.github/workflows/build-image.yml`](./.github/workflows/build-image.yml)
finishes, download its `fairphone-fp2-image` artifact and unzip it into
`export/` at the repo root (the default directory the flash tasks below look
in).

Flashing needs `fastboot`, not `pmbootstrap`. The flash tasks use the pinned
version mise installs (platform-tools 35.0.2, see `mise.toml`). Don't flash
with a newer Homebrew `fastboot`: 37.0.3 stalls forever on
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

### Setting up Wi-Fi

The image carries no Wi-Fi config, so after every `flash:rootfs` (which
overwrites `userdata`) set the network again over USB networking — keep the
phone plugged in, give it a minute to boot, then:

```bash
mise run wifi:set <ssid>
```

It asks for the Wi-Fi passphrase (turned into a PSK on the Mac; the
passphrase itself never reaches the phone) and the device user's sudo
password (the `DEVICE_USER_PASSWORD` secret). To switch networks later over
the current Wi-Fi, pass `user@fairphone-fp2.local` as the second argument.
See `scripts/wifi-set.sh` for details.

### Validating a flash

1. **Check it's on the network**: `ping fairphone-fp2.local`. The device
   announces itself over mDNS/Avahi once connected to Wi-Fi — if this never
   resolves, check your router's DHCP client list for an unknown device, or
   use a serial console on `ttyMSM0` (115200 baud) for the most direct view
   of what happened during boot.
2. **SSH in**, using the private key paired with the `SSH_PUBLIC_KEY` secret
   baked into the image — there's no password login:
   ```bash
   ssh user@fairphone-fp2.local
   ```
3. **Confirm services are up**:
   ```bash
   rc-status
   ```
   `networking`, `sshd`, `nginx`, `avahi-daemon`, `chronyd`, and `dcron`
   should all show as started. `content-sync` isn't listed: it's not enabled
   at boot for now — see "Updating Content" below.
4. **Confirm Wi-Fi actually associated**:
   ```bash
   iw dev wlan0 link
   ip addr show wlan0
   ```
5. **Check the appliance is actually serving something**:
   ```bash
   curl http://fairphone-fp2.local/status.json
   ```

## Updating Content

Push a static-site tarball (gzipped, with `index.html` at its top level)
from your Mac:

```bash
mise run content:push path/to/site.tar.gz
```

It uploads over SSH to `user@fairphone-fp2.local` (pass another target as a
second argument, e.g. `user@172.16.42.1` over USB) and asks once for the
device user's sudo password. The tarball is checked for `index.html` before
anything is sent and unpacked into a staging dir first, so a bad upload
never leaves the site empty — see `scripts/content-push.sh`.

### Alternative: pull from a URL

The device can also fetch the tarball itself from a URL you control,
conditionally via ETag so an unchanged tarball isn't downloaded again — see
`aports/fp2-server/content-sync.sh`:

```bash
mise run content:pull https://example.com/site.tar.gz   # this URL, once
mise run content:pull                                   # the device's CONTENT_URL
```

Both run `fp2-sync` on the device over SSH (`--target` picks another SSH
target) and ask once for the sudo password. `content_etag` in `status.json`
reflects the last successfully synced version.

The no-argument form needs `CONTENT_URL`, which ships empty in
`aports/fp2-server/content-sync.confd`, so set it by hand after each flash:

```bash
ssh user@fairphone-fp2.local
sudo vi /etc/conf.d/content-sync
# set: CONTENT_URL="https://raw.githubusercontent.com/<you>/<content-repo>/<branch>/site.tar.gz"
```

`content-sync` is shipped but not enabled at boot, so nothing fetches on its
own. To bring back the boot-time pull, re-add
`rc-update -q add content-sync default` to
`aports/fp2-server/fp2-server.post-install` and drop the matching check in
`ci/verify-image.sh`. With `CONTENT_URL` set, that boot-time pull would
replace whatever `content:push` put there.
