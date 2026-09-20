# Shared setup: installs pmbootstrap's system dependencies and the pinned
# pmbootstrap itself.
#
# Assumes a Debian/Ubuntu-like host with apt and sudo - true for GitHub's
# ubuntu-latest runners and for Dockerfile.pmbootstrap-dev's image, which this
# package list is kept in sync with. Adjust the package manager if running this
# on something else.
#
# Sourced, not executed, so the PATH change persists in the calling shell:
#   source ci/lib/setup.sh
set -euo pipefail

# Pin the commit, not the tag. Tag 3.11.1 is an annotated tag object, so
# `git clone --branch 3.11.1` logs "refs/tags/3.11.1 ... is not a commit!" and
# detaches anyway - and a tag can be moved upstream, which would silently change
# what this builds. The tag is kept here as documentation of which release the
# commit belongs to.
: "${PMBOOTSTRAP_VERSION:=3.11.1}"
: "${PMBOOTSTRAP_COMMIT:=130b89d3c391596a1de9c12997b228b1e8a1f692}"

sudo apt-get update -qq
sudo apt-get install -y -qq \
    git ca-certificates sudo procps kpartx util-linux e2fsprogs \
    dosfstools parted rsync ccache tar unzip findutils gawk file \
    xz-utils zstd openssl jq

# Clone by tag (a shallow fetch of a bare SHA needs uploadpack.allowAnySHA1InWant,
# which the server may not grant), then assert the resulting commit below - that
# catches a moved tag without depending on a server option.
#
# Idempotent: the experiment ran one job per fresh VM, so a bare `git clone` was
# safe. A single job that caches its work dir would hit an existing directory
# and fail here instead.
pmb_src="$HOME/pmbootstrap"
if [ ! -d "$pmb_src/.git" ]; then
    git clone --quiet --branch "$PMBOOTSTRAP_VERSION" --depth 1 \
        https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git \
        "$pmb_src"
fi

pip install --quiet --user -e "$pmb_src"
pip install --quiet --user pexpect
export PATH="$HOME/.local/bin:$PATH"

# Verify the pin took, rather than trusting the clone's exit code. If the tag
# ever moves upstream this fails here instead of silently building something
# else - the same "verify values, not exit codes" rule the rest of this pipeline
# follows.
actual_commit="$(git -C "$pmb_src" rev-parse HEAD)"
[ "$actual_commit" = "$PMBOOTSTRAP_COMMIT" ] || {
    echo "pmbootstrap commit mismatch: want $PMBOOTSTRAP_COMMIT, got $actual_commit" >&2
    exit 1
}
echo "pmbootstrap $PMBOOTSTRAP_VERSION @ $actual_commit"
