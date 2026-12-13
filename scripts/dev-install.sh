#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release --locked
mkdir -p ~/.local/bin
ln -sfn "$PWD/target/release/ratknife" ~/.local/bin/ratknife-dev
echo "ratknife-dev -> $PWD/target/release/ratknife"
