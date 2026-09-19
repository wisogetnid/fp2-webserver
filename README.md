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

## Project Overview & Deployment

Refer to [`fp2_appliance_build_plan.md`](./fp2_appliance_build_plan.md) (or [`fp2_appliance_build_plan.txt`](./fp2_appliance_build_plan.txt)) for the full declarative appliance build plan, including:
- Alpine package (`aport`) definitions for `nginx`, `networkmanager`, and `prometheus-node-exporter`
- Observability endpoints (`/healthz`, `/metrics`) and on-device health check tool
- Headless battery-less power configuration (`upower.conf`) and thermal tuning
- Zero-config mDNS discovery (`fairphone-fp2.local`) and ingress tunnel integration (Cloudflare/Pinggy)
- One-step automated deployment via `pmbootstrap` and `fastboot`
