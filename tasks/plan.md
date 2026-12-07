# Implementation Plan: Wi-Fi as a post-flash step

Spec: [`tasks/spec-wifi-post-flash.md`](./spec-wifi-post-flash.md) — read it
first; this plan only orders the work. Task list target: `tasks/todo.md`.
Previous iterations are archived under `tasks/archive/`.

## Overview

Take the Wi-Fi credential out of the build entirely (no CI secret, no build
step, no placeholder in the package) and replace it with a one-command,
post-flash setup over USB-SSH: `mise run wifi:set <ssid>` on the Mac pipes a
Mac-derived PSK to an on-device helper, `fp2-wifi`, which atomically replaces
`/etc/wpa_supplicant/wpa_supplicant.conf` and restarts wlan0.

## Architecture Decisions

Settled in the spec (hex SSID, Mac-side derivation, stdin-only transport,
package owns no Wi-Fi config, one network at a time). Two ordering decisions
specific to this plan:

1. **Hardware unknowns first.** Both open questions in the spec (sudo `-S`
   leaving stdin for the helper; DHCP behaviour on an unassociated wlan0 at
   boot) can be answered on the currently flashed phone with no rebuild —
   Task 1. Their answers can change Tasks 3 and 5, so nothing is built on
   them until they're known.
2. **CI stops injecting before the package stops shipping the template.**
   Removing the template first would make the build's `sed` on a missing file
   fail while the secrets are still set; removing CI injection first leaves a
   green build whose image has placeholder values (Wi-Fi off — which is the
   target state anyway). Every task leaves the build green.

## Task List

### Phase 0: Spike the hardware unknowns
- [ ] Task 1: Verify sudo `-S` stdin passthrough and boot without Wi-Fi config (manual, on device)

### Phase 1: The tool (no device needed)
- [ ] Task 2: `fp2-wifi` on-device helper + tests
- [ ] Task 3: `mise run wifi:set` + tests; retire `wifi:psk`

### Checkpoint: the tool exists
- [ ] `mise run test` passes; Tobias reviews Tasks 2–3

### Phase 2: Out of the build
- [ ] Task 4: CI stops injecting Wi-Fi credentials (+ Tobias deletes the secrets)
- [ ] Task 5: Package ships the helper, not the config; pre-up guard; image asserted credential-free

### Checkpoint: credential-free image
- [ ] CI build green with the secrets deleted; `verify-image.sh` asserts no Wi-Fi credential

### Phase 3: Prove it on hardware, then document
- [ ] Task 6: Flash, set Wi-Fi over USB, reboot, switch networks (manual, spec success criteria 1–4)
- [ ] Task 7: Docs — README, `fp2-appliance.md`, spec status

### Checkpoint: Complete
- [ ] All six spec success criteria met
- [ ] `grep -rnE 'WIFI_PSK|WIFI_SSID|PLACEHOLDER|wifi:psk|wifi-escape'` outside
      `tasks/archive/` and `docs/experiments/` finds nothing

## Risks and Mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| sudo `-S` consumes more than the password line, so `fp2-wifi` gets no/partial input | Med — transport redesign | Task 1 checks it first. Fallback: sudoers rule for exactly `/usr/bin/fp2-wifi` — **ask Tobias first** (spec boundary) |
| DHCP on unassociated wlan0 stalls boot | High — phone unreachable until timeout, history of boot hangs | Task 1 measures it on today's phone; fix lands in Task 5 before any credential-free image is flashed |
| USB-SSH stops working once Wi-Fi is never configured (e.g. ordering with `networking`) | High — no way in after flash | Task 1 boots with no Wi-Fi config *and* reaches the phone over USB; serial/keyboard remain the fallback |
| Reflash wipes Wi-Fi config | Low — accepted in spec | `wifi:set` is one command; README documents it as a post-flash step |
| A future edit reintroduces a credential into the image | Med | Task 5's `verify-image.sh` assertion fails the build on any `psk=` under `/etc` |

## Open Questions

None beyond the spec's two, which Task 1 exists to close.
