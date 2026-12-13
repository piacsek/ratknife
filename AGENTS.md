# AGENTS.md

Notes for agents and humans working on `ratknife`. Keep this file short and
factual; verify against the code before treating anything here as live state.

## What this is

ratknife: Cut releases, not corners: one shared toolkit for every Rust TUI. It will hold the
dev scripts conveyor and harbour share today. Until the first one moves in, the binary only
answers `--help`, `-h`, `help`, `--version`, `-V` and `version`. The repository was scaffolded
from the `rust_tui` recipe, which descends from conveyor, and then trimmed to what ratknife
needs: the gates, the scrub check, `ship.sh`, CI and the automatic release.

## This repository is public

No employer data, ever: no org or repo names, PR numbers or titles, logins, hostnames, cluster
or kube-context names, ticket prefixes. Tests and examples use invented `acme/*` data; docs use
`<owner>/<repo>` placeholders. `scripts/scrub-check.sh` matches the local denylist at
`~/.config/ratknife-dev/denylist` (or the file `RATKNIFE_DENYLIST` names) against what
`ship.sh` publishes: as the first gate, again between `git add -A` and `git commit`, and with
`--outgoing` between `git commit` and `git push` (the branch name, and for every commit no
remote has yet its message, the paths it adds or keeps and the lines it adds). A refused push
leaves the commit local: `git reset --soft HEAD~1`, fix what is named, ship again. The check is
skipped only where the default denylist path is confirmed absent, so CI does not enforce it. It
does not read binary files, commit authors, the PR body, or anything pushed without `ship.sh`.

## Layout

```
src/lib.rs                    `ratknife::main`: `--version`/`-V`/`version`, `--help`/`-h`/`help`, the usage on anything else
src/main.rs                   the binary: calls `ratknife::main`, as a project's `examples/ratknife.rs` does
CHANGELOG.md                  only its `# Changelog` heading on `main`; each release commit writes its sections
rust-toolchain.toml           the one Rust version that local gates and CI run; see Development
scripts/gates.sh              the quality gates; fails loudly, never pipe it through tail
scripts/scrub-check.sh        denylist grep over what a commit would take (see "This repository is public")
scripts/ship.sh               gates + stage + scrub + commit + scrub of the outgoing commits + push; the first push of a branch opens the draft PR
scripts/feeds-binary.sh       reads paths on stdin, prints the ones that feed the binary
scripts/fragments.sh          sourced: reads the pending fragments and refuses a malformed or repeated one
scripts/version-check.sh      `<base> <head>`: the `version` job of `version.yml`; reads the head as git objects, runs nothing from it
scripts/next-version.sh       prints the version the pending fragments ask for, nothing when none is pending
scripts/release-commit.sh     `<version>`: writes the release into `Cargo.toml`, `Cargo.lock` and `CHANGELOG.md`; commits nothing
scripts/release-rewrite.sh    sourced: the release rewrite both `release-commit.sh` and `version-check.sh` use
scripts/releases.sh           sourced: the state of a tag's release
scripts/release-unfinished.sh `<tag>`: whether `build` and `publish` still have work, so a rerun never rebuilds a published release
scripts/previous-tag.sh       `<tag>`: the highest `vX.Y.Z` tag below it, for the generated release notes
scripts/release-tag.sh        the `tag` job of `release.yml`: resume an unfinished tag, else tag what is pending, else nothing
changes/                      one fragment per pull request that feeds the binary; add-only, see Releasing
tests/cli.rs                  runs the real binary
tests/library.rs              `ratknife::main` stays callable from another crate
tests/scripts/                runs the scripts in a scratch directory and repository, with `tests/fixtures/` standing in for `cargo`, `gh` and the scripts they call
tests/AGENTS.md               the testing traps hit so far
.github/AGENTS.md             CI, the `main` ruleset and the release internals
.github/pull_request_template.md  `## Summary` and `## Changes`: the body `ship.sh` opens a draft PR with
```

## Known limits

Accepted limits a reviewer treats as decided. A limit joins the list when a review finding is
declined for good.

- **The `version` check judges "feeds the binary" by path only**, can be pointed by cargo at
  manifests outside its copy, and refuses a fragment name git would quote
  (`.github/AGENTS.md`).
- **`check` builds and tests on Linux only**: a macOS-only break shows first in the release run.
- **No tag ruleset guards `v*` tags**: the owner can still push or delete one by hand.
- **The release attestation records the `main` commit that started the run, not the release
  commit the tag points at** (`.github/AGENTS.md`).

## Working agreements

- **One worktree per branch.** `git worktree add -b <branch> .claude/worktrees/<branch>
  origin/main`, then `git branch --unset-upstream` so the first `ship.sh` push creates
  `origin/<branch>`. Remove the worktree once its PR is merged.
- **TDD is never skipped.** Every change to `src/` or `scripts/` starts with a failing test, run
  and seen red, then the smallest change that goes green, then refactor.
- **Draft PR first.** The first ship on a branch opens the draft PR assigned to the user, with
  the commit subject as its title and the template as its body. Before review, rewrite the
  title in plain language and fill the body: `## Summary` holds at most 3 sentences, split
  across 2 lines with a blank line between them; `## Changes` holds the rest.
- **Review before ready.** Run `/pr-review` on the PR and act on what it finds before
  `gh pr ready`. The reviewers get the intent of the change and this file, run
  `scripts/gates.sh` themselves, and make no edits. The last round is unprimed: no list of
  earlier findings.
- **Merging.** Squash is the only merge method. Never push to `main` directly, never
  force-push. Catch up with `main` on a pushed branch by merging, not rebasing.

## Development

No code comments; names and tests carry the intent. Gates, all required before a task is
done, wrapped by `scripts/gates.sh`:

```
scripts/scrub-check.sh
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
```

`rust-toolchain.toml` pins the Rust the gates and CI run. A toolchain bump is one pull request
that changes the channel there, the `toolchain:` of `ci.yml` and `release.yml`, and
`rust-version` in `Cargo.toml` (its `major.minor`).

Ship with `scripts/ship.sh "<message>"`: `cargo fmt`, gates, commit, push, all under `set -e`,
refusing to run on `main`. Do not hand-roll the chain: piping `gates.sh | tail` once hid a
failure and an unformatted commit slipped through.

## Releasing

The pipeline picks the version; a pull request never does. `main` carries `version = "0.0.0"`
in `Cargo.toml` and a `CHANGELOG.md` holding only its heading; a pull request edits neither.
The version lives in the `v*` tags. With no tag, every fragment on `main` is pending: a `feat`
fragment gives 0.1.0, a `fix` or `internal` one gives 0.0.1.

**A pull request says what kind of change it is in a fragment**, one added file
`changes/<branch>.md` (a branch name holding `/` uses `-`):

```markdown
kind: fix

- `ratknife --help` lists every subcommand.
```

- `kind` is `fix` (patch), `feat` (minor) or `internal` (patch). The bullets are the changelog
  text, written for users. No kind produces a major.
- **A fragment is required exactly when the pull request touches what feeds the binary**
  (`scripts/feeds-binary.sh`). One that touches only tests, docs, scripts or CI needs none and
  releases nothing.
- **`changes/` is add-only.** A fragment on `main` is never edited, renamed or deleted; put a
  correction in a new file. A revert keeps the reverted pull request's fragment and adds one of
  its own.

**The `version` workflow enforces these rules on every pull request into `main`**, and refuses a
version set by hand or a `CHANGELOG.md` edit. Its full list of refusals and the release run are
under "Releasing internals" in [`.github/AGENTS.md`](.github/AGENTS.md).

**After a merge**, watch the run and check the release holds its six assets:

```bash
gh run list --workflow release.yml --limit 3
gh release view --json tagName,assets --jq '.tagName, .assets[].name'
```

Never push, move or delete a `v*` tag by hand: tags come only from the `tag` job of the release
run. If a released version is wrong, release a fix on top.
