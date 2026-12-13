#!/usr/bin/env bash
# Build the release binary and expose it as `ratknife-dev`, separate from the Homebrew `ratknife`.
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release --locked
mkdir -p ~/.local/bin
ln -sfn "$PWD/target/release/ratknife" ~/.local/bin/ratknife-dev
echo "ratknife-dev -> $PWD/target/release/ratknife"
