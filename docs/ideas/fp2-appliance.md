# FP2 Appliance

## Problem Statement

**How might we replace a hand-built phone-server that can't be logged into or
reproduced with a CI-baked image, where the device never needs a keyboard because
it never needs a human?**

## Recommended Direction

**The phone is dumb hardware that runs baked images; the blog is data that arrives
on its own.**

A GitHub Actions Linux runner owns the build. It runs `pmbootstrap`, produces the
armv7 image, and publishes it as a private artifact. The Mac only runs `fastboot`.
This isn't a convenience — `pmbootstrap` does not run natively on macOS, so CI is
the only place a genuinely reproducible build can happen. "Reproducible" then means
a clean runner from scratch every time, not "works on this laptop with whatever
chroot state accumulated."

The OS image is immutable and changes rarely. Content is not in it. An OpenRC
oneshot fetches a raw content tarball from a public URL and unpacks it into the
webroot, conditional on ETag. It runs **at boot**, and **on demand** through the same
script installed as `fp2-sync`. There is no polling timer, so the device performs no
writes at all in steady state. Publishing is `git push` to the content repo followed
by `ssh fairphone-fp2 fp2-sync`; infrastructure changes are `git push` to the
appliance repo, a CI build, and an occasional reflash.

The boot-time run is not the publish path — it is the recovery path. After a power
cut or a reflash the device returns to current content unattended. Publishing stays a
deliberate act, so what the phone serves never drifts underneath it.

Access is a baked SSH public key over the LAN, with Avahi for naming and a DHCP
reservation as the dumb fallback. No remote-access overlay, and critically **no
credentials in the image that expire** — a public key ages out of nothing, so the
image has no shelf life. Public ingress comes later via a Pinggy tunnel on a paid
tier with a custom domain, attractive here precisely because it is driven over
plain SSH: no ARM binary to source, no packaging risk on armv7.

**Confirmed as fact, not assumed:** the image bakes no SSH *host* key at
build time — verified against pmbootstrap and openssh source (no host-key
logic in pmbootstrap; Alpine's `sshd.initd` generates them in `start_pre` via
`ssh-keygen -A`, guarded on the files not existing) and asserted on every
build by `ci/verify-image.sh`. Host keys are per-device, generated at first
boot, so a reflash changes the host key and `ssh` will warn about it — a
routine annoyance given reflash is the accepted recovery path, not a design
flaw. Separately, `postmarketos-base-sudo` ships `%wheel ALL=(ALL) ALL` with
no `NOPASSWD`, and root is locked at install time — see the account-password
bullet under MVP Scope for why the password is a real secret rather than a
discarded value.

## Key Assumptions to Validate

- [x] **`pmbootstrap` can run fully non-interactively in GitHub Actions** — write a
      throwaway workflow that builds *any* package before building the real one. If
      this fails, the whole direction changes. Test this first.
      **Validated 2026-09-19: Experiment 01 passed all four stages for real on
      GitHub Actions** (run
      [35466878642](https://github.com/wisogetnid/fp2-webserver/actions/runs/35466878642)),
      including a full `install` + `export` + artifact upload for
      `fairphone-fp2`, in under 5 minutes of wall-clock time with no disk
      pressure. See `docs/experiments/01-pmbootstrap-in-ci.md` for the full
      writeup and the `pexpect`-based `init` driver the wizard required.
- [ ] **A baked key + `UI=none` yields a reachable box with zero physical
      interaction** — flash, then SSH in without ever looking at the screen. This is
      the assumption that dissolves the current blocker.
      **Deliberately left unchecked.** Iteration 1's `ci/verify-image.sh` now
      proves, on every build, that the baked key is genuinely in the image —
      by fingerprint, not inferred from a log line's absence (see
      `tasks/plan.md` Decision 6/7). What it cannot prove is the other half of
      this assumption: that a flashed device actually boots, brings up
      networking, and answers SSH with zero physical interaction. Nothing has
      booted yet. Checking this box on build-time evidence alone would be
      exactly the "theatre" the next assumption below warns against — it stays
      open until a real flash happens.
- [ ] **Building the same aport for `qemu-amd64` in CI catches real config errors**
      — deliberately break `nginx.conf` and confirm CI goes red. If it doesn't, the
      test is theatre.
- [ ] **The boot-time sync runs only once the clock is right and the network is up**
      — cold-boot with the router off, bring it back, and confirm the device serves
      current content with no manual help. Boot ordering is the risk here, not wear.
- [ ] **Pinggy's paid tier covers custom domains, including TLS** — verify on their
      pricing page before paying, then run a tunnel 48 hours under
      `supervise-daemon`.

## MVP Scope

**In scope**

- GitHub Actions workflow producing an armv7 image as a **private** artifact
  (90-day default retention is acceptable).
- **No secret (Wi-Fi PSK, the real SSH public key) is ever committed to the
  repo**, regardless of the repo's current visibility — the repo may go public
  later, and git history doesn't forget. Both are injected at build time from
  GitHub Actions repository secrets (e.g. `secrets.WIFI_PSK`,
  `secrets.SSH_PUBLIC_KEY`) and passed to `pmbootstrap` as env vars /
  `pmbootstrap install --password`/`config ssh_keys` inputs — never written to
  a file that gets `git add`ed. Only the resulting **image artifact** needs to
  stay private (see above); the repo and its source do not need to.
- **The account password is a secret, not a discarded value.** `pmbootstrap
  install --password` is mandatory — pmbootstrap has no non-interactive path
  that skips it — and `postmarketos-base-sudo` ships `%wheel ALL=(ALL) ALL`
  with no `NOPASSWD`, with root locked by the same install step. A password
  nobody knows would therefore mean no `sudo`, no `apk add`, no
  `rc-service restart`, and no serial or framebuffer console recovery (the FP2
  has both), leaving reflash as the only way back in. Generated 32 random bytes
  once, offline, kept in a password manager with a copy in
  `secrets.DEVICE_USER_PASSWORD` — every recovery path stays open, and the
  baked `$6$` hash is exactly as unattackable as a discarded one would have
  been. GitHub Actions secrets are write-only, so the password manager copy is
  the source of truth, not the GitHub UI.
- The `fp2-server` APK: nginx, `sshd` with `authorized_keys` and password auth
  disabled, Avahi, `UI=none`.
- A `content-sync` OpenRC oneshot: `curl` + `tar` from a raw tarball URL,
  ETag-conditional. Runs at boot; the same script is installed as `fp2-sync` so a
  post can be published on demand over SSH. No timer and no cron for content.
- `chrony` added to `depends`, with `content-sync` ordered `after` it. The FP2 has
  no RTC battery, so a cold boot starts at the wrong time and TLS on the content
  fetch fails. Time is load-bearing in this design.
- `/var/log` on tmpfs — eMMC wear is the real hardware risk on a phone this old.
- `status.json` written by cron to a tmpfs path (e.g. under `/run`) and served by
  nginx via an `alias`, so periodic telemetry costs no flash writes either.
- `deploy.sh` reduced to `fastboot flash`.

**Done when:** a clean checkout, a `git push`, and one flash produce a phone serving
the site on the LAN — and a second `git push` to the content repo changes what it
serves without touching the device.

## Not Doing (and Why)

- **Pinggy tunnel in v1** — prove pull-and-serve on the LAN first. Adding ingress
  later is a config change, not a redesign.
- **`prometheus-node-exporter`** — nothing would scrape it. Metrics with no
  collector are write-only. `status.json` answers the same questions by loading the
  site.
- **`cloudflared` and Tailscale** — superseded by Pinggy and by LAN-only access.
  Each was also a secret with an expiry date living inside the image.
- **Thermal and CPU-governor tuning** — optimising something unmeasured. eMMC wear
  is the real risk, which is why `/var/log` is on tmpfs and the pull is conditional.
- **Moving the Wi-Fi PSK out of the image** — instead, the appliance goes on an
  isolated IoT/guest SSID with a throwaway PSK. A leaked credential is then worth
  nothing, and the security win comes from segmenting an unpatchable 2015 device off
  the main network rather than from a more complicated build. The repo itself can
  still go public later: the PSK (and the SSH key) come from GitHub Actions
  repository secrets at build time, never from a committed file — see the
  secrets-handling bullet in MVP Scope above. Only the resulting artifact must
  stay private.
- **A polling timer for content** — considered and dropped. Natural reboots are far
  too rare on an always-on box, and using reboot *as* the publish trigger would make
  the riskiest routine operation on eight-year-old hardware also the most frequent
  one. Boot-time sync plus an explicit `fp2-sync` gives freshness without background
  writes. The accepted cost: publishing works only from the LAN, so a post pushed
  from elsewhere goes live when you are next home.
- **Baking content into the APK** — fuses the writing cadence to the firmware
  cadence, and the slow one wins. This is the single biggest change from the
  original plan.
- **Generalising to other devices** — the most seductive way to avoid getting one
  device working.

## Open Questions

- Which Pinggy tier includes custom domains, and how is TLS handled for them?
- Does postmarketOS already ship an NTP client? If so, `chrony` will conflict on
  port 123 and should be dropped from `depends`.
- Does USB networking (around `172.16.42.1`) work on this FP2? Worth verifying
  regardless — it is a second way into the device that needs no network at all, and
  the route to publishable credential-free images later.
