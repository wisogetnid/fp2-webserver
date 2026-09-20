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
