# Shared setup for Experiment 01 (docs/experiments/01-pmbootstrap-in-ci.md):
# installs pmbootstrap's system dependencies and the pinned pmbootstrap itself.
#
# Assumes a Debian/Ubuntu-like host with apt and sudo - true for GitHub's
# ubuntu-latest runners and for Dockerfile.pmbootstrap-dev's image, which this
# package list is kept in sync with. Adjust the package manager if running this
# on something else.
#
# Sourced, not executed, so the PATH change persists in the calling shell:
#   source ci/lib/setup.sh
set -euo pipefail

: "${PMBOOTSTRAP_VERSION:=3.11.1}"

sudo apt-get update -qq
sudo apt-get install -y -qq \
    git ca-certificates sudo procps kpartx util-linux e2fsprogs \
    dosfstools parted rsync ccache tar unzip findutils gawk file \
    xz-utils zstd openssl

git clone --quiet --branch "${PMBOOTSTRAP_VERSION}" --depth 1 \
    https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git \
    "$HOME/pmbootstrap"
pip install --quiet --user -e "$HOME/pmbootstrap"
pip install --quiet --user pexpect
export PATH="$HOME/.local/bin:$PATH"
