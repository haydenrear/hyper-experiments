#!/usr/bin/env bash
# Install the meta-harness binary for the hyper-experiments skill.
#
# skill-manager runs this as the `skill-script:meta-harness` CLI dependency.
# It builds meta-harness at a pinned commit and links the binary into
# $SKILL_MANAGER_HOME/bin/cli/meta-harness. To move the pin, change
# META_HARNESS_REV below; skill-manager reruns the script when it changes.
#
# Overrides:
#   META_HARNESS_SOURCE_DIR  build from this local checkout instead of git
#   META_HARNESS_GIT_URL     git URL to install from (the repo is private;
#                            the default relies on your git credentials)
#   META_HARNESS_REV         commit to build
set -euo pipefail

META_HARNESS_REV="${META_HARNESS_REV:-e44f685c50b6618a1087d27f2fe31b156ff00bd5}"
META_HARNESS_GIT_URL="${META_HARNESS_GIT_URL:-https://github.com/haydenrear/meta-harness}"

: "${SKILL_MANAGER_BIN_DIR:?}"
: "${SKILL_MANAGER_CACHE_DIR:?}"

if ! command -v cargo >/dev/null 2>&1; then
  echo "cargo is required to build meta-harness (install Rust: https://rustup.rs)" >&2
  exit 1
fi

install_root="$SKILL_MANAGER_CACHE_DIR/skill-script-hyper-experiments-meta-harness"
cli_bin_dir="${SKILL_MANAGER_HOME:-$(cd "$SKILL_MANAGER_BIN_DIR/.." && pwd)}/bin/cli"
mkdir -p "$install_root" "$cli_bin_dir"

# Use the git CLI for fetches so credential helpers and SSH agents work for
# the private repository.
export CARGO_NET_GIT_FETCH_WITH_CLI=true

if [ -n "${META_HARNESS_SOURCE_DIR:-}" ]; then
  cargo install --locked --force --root "$install_root" \
    --path "$META_HARNESS_SOURCE_DIR/crates/meta-harness"
else
  cargo install --locked --force --root "$install_root" \
    --git "$META_HARNESS_GIT_URL" --rev "$META_HARNESS_REV" meta-harness
fi

ln -sfn "$install_root/bin/meta-harness" "$cli_bin_dir/meta-harness"
"$cli_bin_dir/meta-harness" --version
