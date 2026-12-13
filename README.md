# ratknife

Cut releases, not corners: one shared toolkit for every Rust TUI.

## Installation

Take a tarball from the [latest release](https://github.com/piacsek/ratknife/releases/latest)
(macOS arm64 and x86_64, Linux x86_64; each has a `.sha256` and a build-provenance
attestation).

## Usage

```sh
ratknife --version   # or -V, or version
ratknife --help      # or -h, or help
```

## Development

```sh
scripts/gates.sh          # scrub check, fmt, clippy, tests
scripts/ship.sh "message" # gates, commit, push, draft PR
```

Guidelines live in `AGENTS.md`.
