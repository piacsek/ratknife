# .github

The CI workflows and the branch protection around them, and the release
internals (Releasing internals, below). What a pull request author needs to release is in Releasing
in the root `AGENTS.md`. The workflows, scripts and most of the learnings below come from conveyor,
a sibling project by the recipe's author; a number measured there says so.

## CI

`.github/workflows/ci.yml` runs on every push to `main` and every pull request: a `check` job
(`cargo fmt --check`, clippy `-D warnings` and `cargo test`, both with `--locked`), an `audit` job
(`cargo audit`).
`tests/scripts/ci_workflow.rs` pins the `check` job step by step. Learnings from conveyor's CI
speed-up, when its pipeline went from about 3 min 20 s to 37 s:

- **Measure before touching anything.** Per-step timings are one call away:
  `gh run view <run id> --json jobs --jq '.jobs[] | .name, (.steps[] | .name, .startedAt, .completedAt)'`.
  conveyor's pipeline was bound by one step: `rustsec/audit-check` ran `cargo install cargo-audit`
  from source on every run (about 3 min 10 s).
- **Never `cargo install` a tool in CI.** Take the release binary instead:
  `taiki-e/install-action` with `tool: <name>` downloads the binary and checks it against the
  sha256 committed in the pinned action; `fallback: none` keeps it from quietly falling back to
  `cargo-binstall` and a source build when the download fails. The same applies to any future
  tool (`cargo-insta`, `cargo-deny`).
- **Do not build what another workflow already builds.** `check` runs no `cargo build --release`:
  `release.yml` is what proves the release profile.
- **One test invocation.** `cargo test` runs every suite in one pass; two invocations rebuild the
  test harness twice for nothing.
- **The floor is setup.** Job setup, checkout, toolchain and the `Swatinem/rust-cache` restore
  take most of `check`; fmt, clippy and tests are seconds. Shaving further means caching a
  container image, not touching cargo.
- **Trade-off taken.** `rustsec/audit-check` opens a GitHub issue when a new advisory hits
  `main`; with plain `cargo audit` a red `audit` check is the only signal. Add a `schedule`
  trigger if advisories should be caught between pushes.
- **Pins.** Every action stays pinned to a commit SHA with the tag in a trailing comment (see
  Releasing internals below for how to bump one).
- **`main` is protected by a ruleset** (`main`, id 29394436, Settings → Rules): a pull request,
  the required status checks `check` and `audit` with the branch up to date with `main` before
  it merges (`strict_required_status_checks_policy: true`), linear history, squash as the only
  merge method, no force-push or deletion, and no bypass for anyone. `version` is required once
  it reports on `main` (see Owner steps), since a required check that never reports blocks every
  merge and a `pull_request_target` workflow cannot report on the pull request that adds it.
  Which checks the ruleset requires now:

  ```bash
  gh api repos/piacsek/ratknife/rulesets/29394436 --jq '.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context'
  ```

  The checks are matched by job name, so renaming a required job of `ci.yml` blocks every merge,
  the rename's own pull request included; once `version` is required, renaming it lets the
  rename's own pull request merge (the copy on `main` still reports the old name) and then blocks
  every later one until the ruleset names the new job; an advisory with no fixed version does the
  same through `audit`. Disable the ruleset to get out
  (`gh api -X PUT repos/<owner>/<repo>/rulesets/<id> -f enforcement=disabled`), fix, and enable it
  again. The up-to-date rule exists because every merge to `main` is released unattended and the
  release run only builds, so a pull request's green CI must be a test of exactly what `main`
  becomes. A pull request behind `main` is updated with a merge of `main` (never a rebase of a
  pushed branch), and that push runs the checks again. Squash is the only method the ruleset and
  the repository settings allow: the `version` check judges the pull request's head tree against
  `main`, and a squash lands exactly that tree; a rebase-merge would replay the pull request's
  non-merge commits and drop its merge commits, so a rule broken in one commit and undone inside
  a merge of `main` could land although the check never saw that tree. If another merge method is
  ever allowed, the check must first learn to judge what that method lands.
- **An Actions event policy lets `pull_request_target` run.** GitHub blocks that event on a
  public repository with no event policy: the run ends in a startup failure with no job, so the
  required `version` check never reports and every pull request stays blocked. Policy 31061
  allows `pull_request_target` for `version.yml` only.
- **`version.yml` keeps the version out of pull requests.** One job, named `version`. It runs on
  `pull_request_target` (opened, synchronize, reopened, edited; base `main` only), not
  `pull_request`, because that event runs the workflow as it is on `main`: a pull request that
  edits `version.yml` or `scripts/version-check.sh` is still judged by the `main` copies, so it
  cannot weaken the check that judges it (proven in conveyor: a pull request that bumped the
  version and rewrote the script to `exit 0` stayed red). The flip side: a change to the check is
  exercised only after it merges, and the pull request that adds the workflow is not checked at
  all. That is this repository's phase 0 pull request: `main` holds neither the workflow nor the
  script before it merges, so its proof is `scripts/version-check.sh origin/main HEAD` run locally
  before it is marked ready. The job checks out `main` (the event's default ref), fetches
  the `v*` tags and `refs/pull/<number>/head` (which exists in the base repository for a fork
  too), and runs `scripts/version-check.sh HEAD <head sha>`. The pull request is only data: the
  script reads it with `git diff` against the merge base and `git show`, never checks it out and
  never runs a file from it, so `.gitattributes`, hooks or scripts in the pull request do
  nothing. The one program it runs on the head is
  `cargo metadata --no-deps --offline --format-version 1`, which decides the package version, and
  it runs it on a copy: `git ls-tree -r -z <head>` lists the regular files of the head, each
  `Cargo.toml` is written with `git cat-file blob` and every other file as an empty placeholder
  (cargo only checks that a target file exists), into a fresh `mktemp -d` directory outside the
  checkout that is removed on exit. Symlinks, submodules, any path with a `.cargo` component and
  any `rust-toolchain` or `rust-toolchain.toml` (any case, any depth) are never written;
  `git archive` and `git checkout-index` are not used because they apply the head's
  `.gitattributes` (`export-subst`, filters). cargo runs from an empty directory of its own, so
  neither cargo nor rustup looks for configuration or a toolchain file in the copy, under `env -i`
  with only `PATH`, `HOME` and `CARGO_HOME` (both an empty directory of the scratch area),
  `RUSTUP_HOME` and `RUSTUP_TOOLCHAIN` (the caller's, else `stable`), so no wrapper, `RUSTFLAGS`,
  target directory or user configuration applies. `cargo metadata --no-deps` runs no build script
  and no proc macro and resolves nothing. It runs a second time on the same copy after the check
  has rehearsed the release there: when cargo reads `0.0.0`, the copy's `Cargo.toml` is rewritten
  with the functions `scripts/release-commit.sh` uses (`scripts/release-rewrite.sh`) to a probe
  version drawn from `/dev/urandom` on every run (a major of 100000 or more), and cargo, the
  `build` job's `grep -m1 '^version = '` line and the release script's own verification must all
  read the probe (the lock is rehearsed the same way, as text). So a manifest passes only in the
  plain form the line rewrite handles (`[package]` alone on its line, `version = "0.0.0"` as its
  own line under it, no other `version = ` line above it). The probe is not a fixed value because
  a fixed one can be planted above `[package]`. `tests/scripts/version_check_head.rs` proves that
  a head carrying a `build.rs`, a `.cargo/config.toml` naming a `rustc-wrapper`, `rustc`, aliases
  and `[env]`, or a toolchain file naming a toolchain that does not exist gets its normal verdict
  and nothing it names runs. The check reads cargo's JSON without `jq`: only output starting
  exactly as cargo writes it is read, and the root package is the one whose `manifest_path` is the
  copy's own `Cargo.toml`.
  Workflow commands: the check step echoes `::stop-commands::<token>` before the script, with a
  token made in that step from `/dev/urandom`, folds the script's stderr into stdout, and echoes
  `::<token>::` after it, exiting with the script's code. Between the two the runner reads no
  workflow command, so a path, a fragment line or a cargo error a pull request controls can only
  be printed. The file list comes from git, not the REST files API, which pages 100 at a time and
  stops at 3000 files; `git diff -M` also reports renames. The job holds `contents: read` only, no
  secret, and its one action is pinned. The checkout keeps no credentials
  (`persist-credentials: false`); only the fetch step gets the token, as an `extraheader` in
  `GIT_CONFIG_*` variables of that one step. Draft pull requests are checked like any other. A
  pull request opened against another branch is not checked; retargeting it to `main` starts a
  run (`edited`), and so does an edit of its title or body, which only repeats the check. The job
  runs only while the pull request is open (`if: github.event.pull_request.state == 'open'`):
  after a merge, `main` already holds the pull request's fragment, so an edit of a merged pull
  request's title or body would fail with "is taken on main". `tests/scripts/version_workflow.rs`
  pins the trigger, the job name, the open-only guard, the token and where it goes, the absence
  of a checkout of the pull request and the job's `timeout-minutes: 5`.
  Known and left: a fragment whose file name git would quote is refused as not a fragment, by
  design; a force-push landing between the event and the fetch makes the superseded run fail with
  "is not a commit here", which the run of the newer push replaces; "feeds the binary" is judged
  by path only (`scripts/feeds-binary.sh`), so once `src/` includes or points at a path outside
  it (`include_str!`, `#[path]`, a symlink, `build =` in `Cargo.toml`), later edits to that path
  need no fragment, and edits to `release.yml` or the release scripts never need one, although
  they change what a release builds; and `cargo metadata` on the copy can be pointed at manifests
  outside it (`workspace.members` with an absolute or `..` path, `package.workspace`, path
  dependencies), which opens only files named `Cargo.toml` and runs nothing, while
  `timeout-minutes: 5` caps a glob over the whole filesystem.
- **`release.yml` is the release queue** (details in Releasing internals below). It starts on
  every push to `main` and on `workflow_dispatch`, never on a tag, under
  `concurrency: { group: release, cancel-in-progress: false }`: one run at a time, and GitHub keeps
  one waiting run per group, cancelling the older waiting one when a newer push arrives. That is
  safe only because a run never releases "the commit that started me": the `tag` job checks out
  `main` at its head and releases every fragment pending since the newest tag. The decisions live
  in `scripts/release-tag.sh` (resume an unfinished tag, else tag what is pending, else nothing)
  with its tests in `tests/scripts/release_tag.rs`; the YAML only wires jobs. The `tag` job is the
  only one besides `publish` with `contents: write`, which it uses to push one tag
  with the job's own token; a push made with that token starts no workflow, so the build and
  publish jobs run in the same run, from the tag. Both first run
  `scripts/release-unfinished.sh <tag>` and skip their other steps when the release is already
  complete (published, not a draft, six assets), so a rerun never replaces published assets. That
  check is a step, not a job, on purpose: `gh run rerun --failed` reruns the failed jobs and the
  ones that need them, never a job they need, so a separate gate job would keep its old answer.
  Nothing is ever pushed to `main` (the ruleset has no bypass actor, so nothing could be). The
  attestation is skipped in a private repository, so the same file can be proven in a private
  throwaway repository, as conveyor's was.
- **A merged pull request's branch is deleted** by the repository setting
  `delete_branch_on_merge`. A branch closed without merging is deleted by hand.
- **No tag ruleset guards `v*` tags; the owner can still push or delete one by hand.** In
  conveyor, a tag ruleset letting only the release workflow's `GITHUB_TOKEN` create `v*` tags
  could not be tried: the private throwaway repository's plan refused rulesets. GitHub's ruleset
  docs list GitHub Apps as bypass actors without saying whether the job token counts as the
  GitHub Actions app, and a wrong guess makes every release run fail at the tag push. A
  `deletion` rule would also stop the recovery in Releasing internals ("When the newest tag can
  never build") until the ruleset is disabled.
- **`check` runs clippy and the tests with `--locked`.** Without it cargo quietly updates a stale
  `Cargo.lock` on the runner, so a pull request that changed dependencies and forgot the lock
  would be green everywhere until `cargo build --release --locked` in the release run refused
  it, after the tag was pushed. The local gates (`scripts/gates.sh`) do not pass `--locked`:
  there cargo updating the lock is how the lock gets written, and the change shows up in
  `git status`.
- **Known and left: `check` builds and tests on Linux only.** The tests never run on macOS. A
  change that breaks only the macOS build, or fails only in the release run's `build` job (its
  own flags or target), merges and fails after its tag is pushed; that is the "newest tag can never
  build" case in Releasing internals below.

## Releasing internals

How the `version` check judges a pull request and how a release run tags, builds, publishes and
recovers. What a pull request author needs (the fragment, its `kind`, the tag rules) stays in
Releasing in the root `AGENTS.md`.

**The first release, from zero tags.** No `vX.Y.Z` tag means "never released": every script
counts from the empty tree at version 0.0.0, and the released changelog is empty. So the first
merge with a `feat` fragment would release v0.1.0, and one with only patch kinds (`fix` or
`internal`) releases v0.0.1; the phase 0 fragment is `kind: fix`, so the first release is v0.0.1.
Each case is a test in `tests/scripts/`:

| Script | With no tag | Proven by |
| --- | --- | --- |
| `fragments.sh` `last_tag` | prints nothing and succeeds | `next_version.rs`, `release_tag.rs` |
| `fragments.sh` `released_tree` | the empty tree: every fragment is pending, none was released | `next_version.rs`, `version_check.rs` |
| `next-version.sh` | bumps from 0.0.0 | `next_version.rs` |
| `release-commit.sh` | the version must be above 0.0.0; `CHANGELOG.md` is the `# Changelog` heading and the new section alone, whatever `main` holds | `release_commit.rs`, `release_commit_first.rs` |
| `release-tag.sh` | no release to resume, so no `gh` call: tags what is pending, or nothing | `release_tag.rs` |
| `version-check.sh` | no refusal for the missing tag; repeats are checked against nothing released | `version_check.rs` |
| `release-unfinished.sh`, `releases.sh` | answer `missing` for a release that does not exist | `release_unfinished.rs` |
| `previous-tag.sh` | prints `previous_tag=` (empty) for the lowest tag, which the release action treats as unset | `previous_tag.rs` |

A clone without its tags reads as "never released" too. The release and version workflows fetch
every `v*` tag before running the scripts, so only a local run can see that state.

**The `version` check enforces the fragment rules of Releasing in the root `AGENTS.md` on every
pull request into `main`** (`.github/workflows/version.yml`, details in the `version.yml` bullet
under CI). `scripts/version-check.sh <base> <head>` refuses the pull request, naming the file and
what to do instead, when:

- a path it changes holds a control character (a newline, a tab, any byte below 0x20, or 0x7f):
  the check stops there, before anything else, and prints only how many such paths there are,
  since a newline would split one path into two and could inject a workflow command through its
  output;
- cargo, asked about the `Cargo.toml` at its head, reads a version of the root package other
  than `0.0.0`, cannot load the manifest at all (the refusal quotes cargo's first `error` line),
  finds no package at the root (a virtual manifest) or one not named `ratknife`; a workspace member
  keeps its own version. The check never reads the version itself: a decoy line in a multi-line
  string or inline table, or a key spelled with an escape, fooled every line reader conveyor
  tried, while cargo is what decides. Without `cargo` on `PATH` the check fails rather than
  passes;
- cargo reads `0.0.0`, but the release could not set the version: the check rehearses the
  release on its copy of the head, applying to `Cargo.toml` and `Cargo.lock` the very rewrite
  `scripts/release-commit.sh` applies (the functions of `scripts/release-rewrite.sh`, shared by
  both) with a probe version, and refuses unless the release script's own verification passes,
  cargo reads the probe, the line the `build` job of `release.yml` compares with the tag
  (`grep -m1 '^version = ' Cargo.toml | cut -d'"' -f2`, the same spelling there, here and in
  `release-commit.sh`, pinned by `tests/scripts/version_check_release.rs`) reads it, and the
  lock's `ratknife` entry reads it by the lock rules below. The rewrite works line by line, so
  `Cargo.toml` keeps one plain form: `[package]` alone on its line (no comment, no spaces),
  `version = "0.0.0"` as its own line under it (not `version="0.0.0"`, not a quoted key, not
  `version.workspace = true`), LF line endings, and no other line starting with `version = `
  above it;
- `Cargo.lock` holds a `ratknife` entry other than `0.0.0`, none, or more than one entry of that
  name;
- `Cargo.lock` at its head is not in the one shape cargo writes it in: it holds a multi-line
  string, a line whose key is `name` or quoted is not exactly `name = "<crate>"` (letters, digits,
  `_` and `-`), or a `name = "ratknife"` line is not right after a `[[package]]` line and right
  before its `version = "..."` line; the refusal says to regenerate it with cargo
  (`cargo update --workspace`);
- it changes `CHANGELOG.md` at all (`main` holds only its `# Changelog` heading; only a release
  commit writes a section);
- it edits, deletes or renames a file under `changes/`, or renames a file into it;
- a fragment it adds is not a direct child `changes/<name>.md`, its name is already on the tip of
  `main` (a branch behind `main` re-adding a fragment `main` gained later; it does not count as
  the pull request's fragment), or `fragment_kind` or `refuse_repeats` of `scripts/fragments.sh`
  refuses it (the same functions the release run uses, read at the pull request's head through
  `fragments_at`; `fragment_kind` refuses a carriage return anywhere but at the very end of a
  line), or it repeats a bullet of a fragment `main` holds that the last tag does not (compared
  as `refuse_repeats` compares, naming both files; before any release, every fragment on `main`
  counts): once the two land in different releases the later release run would refuse on every
  run, and with `changes/` add-only nobody could repair it;
- a path it changes feeds the binary (`scripts/feeds-binary.sh`, a rename counting both of its
  paths, `CHANGELOG.md` left out since it is refused anyway) and it adds no fragment.

Past the control character check it reports every refusal, not only the first. Every line it
writes to stderr starts with `version check: `, the lines of the `scripts/fragments.sh` functions
included (with a carriage return turned into a space), so a path or a fragment line starting with
`::` is never the first thing on a line. The prefix alone does not keep a pull request from
issuing a workflow command: the runner also reads the legacy `##[warning]...` form anywhere in a
line. What does is the workflow's `::stop-commands::<token>` (see the `version.yml` bullet). The
check judges the head's tree, which is exactly what a squash lands, so squash stays the only merge
method `main` allows until the check learns to judge what another method lands.

**The release run.** `.github/workflows/release.yml` starts on every push to `main` (and by hand:
`gh workflow run release.yml`) and runs one at a time (`concurrency: release`). Its `tag` job
checks out `main` at its current head, not the commit that started it, fetches every `v*` tag
(release commits are reachable only from their tags) and runs `scripts/release-tag.sh`:

1. The newest `vX.Y.Z` tag, when its release is not `complete` (published, not a draft, holding
   exactly the three tarballs and their `.sha256`; `scripts/releases.sh`), is unfinished (only the
   newest tag is looked at): the run builds and publishes that tag and computes nothing new. A
   draft counts as unfinished: `softprops/action-gh-release` creates the release as a draft,
   uploads, then publishes, so a run that dies in between leaves a draft that may already hold
   every asset. A release holding any other asset stops the run; remove that asset by hand.
   Fragments merged since that tag wait for the next run, and the run says so in a
   `::warning::`. With no tag at all there is nothing to resume and `gh` is not called.
2. Otherwise `scripts/next-version.sh` reads the fragments added since that tag (since the empty
   tree when there is none); none means nothing to release: `build` and `publish` are skipped,
   and the run is green.
3. Otherwise `scripts/release-commit.sh` writes the version into `Cargo.toml` and `Cargo.lock` and
   a `CHANGELOG.md` with the new section above the last tag's (the new section alone for the
   first release). Before the changelog it reads `Cargo.toml` with the `build` job's own line and
   asks `cargo metadata --no-deps --offline` whether the package version now reads the release;
   on any other answer it puts `Cargo.toml` and `Cargo.lock` back and refuses, so no tag is
   pushed. The `tag` job installs no toolchain: it calls the rustup `cargo` that GitHub's
   `ubuntu-latest` image carries, on the image's preinstalled `stable`. The pin of
   `rust-toolchain.toml` is deliberately not applied there: the job sets
   `RUSTUP_TOOLCHAIN: stable`, because otherwise rustup would
   download the pinned toolchain before `cargo metadata`, a new network step in the job that
   pushes the tag, whose failure would stop the release. `cargo metadata --no-deps` only reads the
   manifest, so any recent cargo answers the same. The confirmation is skipped silently when cargo
   is not on `PATH`. The job commits the release as `github-actions[bot]` (`Release vX.Y.Z`) on
   top of `main` and pushes only the tag. `main` never moves; the tag push starts no other run.

Then `build` and `publish` each start with `scripts/release-unfinished.sh <tag>` and skip every
other step when the tag's release is already `complete`, so no run, a rerun of an old one
included, rebuilds a published version or replaces its assets. Otherwise `build` (one
`macos-latest` job for both Apple targets, Intel cross-compiled, and one Linux job) checks out the
tag, refuses it when `Cargo.toml` there reads another version, and packages one flat tarball per
target (`ratknife-<target>.tar.gz` holding just the binary) plus `.sha256`. Its toolchain step
installs the pinned version with the targets and the rustfmt and clippy that
`rust-toolchain.toml` names, so `cargo` downloads nothing. `publish` attests the tarballs
(`gh attestation verify <tarball> --repo piacsek/ratknife`) and creates the release with generated
notes. **The notes name the previous tag.** Every tag sits on a release commit reachable only
from that tag, so no release tag is an ancestor of the next one, and GitHub, left to pick the
previous tag itself, takes the nearest ancestor tag. `publish` therefore runs
`scripts/previous-tag.sh <tag>` (when the tag is unfinished) and passes its answer to
`softprops/action-gh-release` as `previous_tag`. The script reads the repository's tag names with
`gh api --paginate`, keeps only names of the exact shape `vX.Y.Z`, and prints `previous_tag=` and
the highest of them below `<tag>` in version order (`v0.10.0` above `v0.9.0`). For the lowest
release tag (v0.0.1, the first release, included) it prints `previous_tag=` with nothing
after it, which the action at its pinned commit reads as
`INPUT_PREVIOUS_TAG?.trim() || undefined`, so GitHub picks as it would unasked.
When `gh` fails it exits 1 naming the tag, before any release is created, and a
rerun resumes. **What the attestation proves:** its subjects are the digests of the published
tarballs, but the source commit it records is the commit of the event that started the run (a
commit on `main`), not the release commit the tag points at, which is what was built. When the
run was not queued behind later merges, the two trees differ only by the version in `Cargo.toml`
and `Cargo.lock` and by `CHANGELOG.md`.

Asset names carry no version so `releases/latest/download/` links stay valid.

Merges in quick succession queue up: GitHub keeps one waiting run per group and cancels the
older waiting one, which is harmless because every run releases everything pending at the head of
`main`. A cancelled `release` run is therefore normal; a red one is not.

**When a run fails or a job is stuck** (a macOS job left in `queued`), cancel it if it is still
going and **start a new run** (`gh workflow run release.yml`) rather than rerunning the old one. A
new run reads the head of `main` with the current workflow file and, when the newest tag is
unfinished (no release, a draft, or an asset missing), finishes it and releases nothing new in
that run, so fragments merged meanwhile wait for the run after it (dispatch one more if nothing
else is coming). A rerun (`gh run rerun <id> --failed`) still works but replays the old run: the
workflow file of its commit, and the tag its `tag` job chose then.

**When the newest tag can never build** (its commit does not compile, or its `Cargo.lock` is
stale, so every run resumes it and fails again): the tag has no published release, so the rule
about released tags (Releasing in the root `AGENTS.md`) does not cover it. Land the fix on `main`
through a pull request, delete the unfinished tag and its draft release if one exists, then start
a new run, which tags the same version again from the fixed `main`. Deleting a tag is the owner's
decision: an agent asks first.

```bash
gh release delete vX.Y.Z --yes
git push origin :refs/tags/vX.Y.Z
gh workflow run release.yml
```

The first command only applies when a draft exists.

Every action is pinned to a commit SHA with the tag in a trailing comment; bump pins with
`gh api repos/<owner>/<repo>/git/ref/tags/<tag>`. Workflows default to `contents: read`; only the
`tag` job (pushes the tag) and `publish` (`contents: write`, `id-token` and `attestations: write`
for `actions/attest-build-provenance`) get more.

## Owner steps

Steps only the owner takes, by hand, outside this repository:

- After the phase 0 merge, add `version` to the required checks of the `main` ruleset
  (`check` and `audit` are required from the start):

  ```bash
  gh api repos/piacsek/ratknife/rulesets/29394436 --jq '{rules: [.rules[] | if .type == "required_status_checks" then .parameters.required_status_checks += [{context: "version"}] else . end]}' > rules.json
  gh api -X PUT repos/piacsek/ratknife/rulesets/29394436 --input rules.json
  rm rules.json
  ```
