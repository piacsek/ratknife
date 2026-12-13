use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use crate::helpers::{calls, link_script, recorder, stderr, which};

#[test]
fn gates_run_every_test_in_one_pass() {
    let dir = tempfile::tempdir().unwrap();
    gates_sandbox(dir.path());

    let output = gates(dir.path());

    assert!(output.status.success(), "{}", stderr(&output));
    assert_eq!(calls(dir.path()).len(), 4);
    assert_eq!(calls(dir.path())[0], "scrub-check.sh ");
    assert_eq!(calls(dir.path())[1], "cargo fmt --check");
    assert_eq!(
        calls(dir.path())[2],
        "cargo clippy --all-targets -- -D warnings"
    );
    assert_eq!(calls(dir.path())[3], "cargo test");
}

fn gates_sandbox(root: &Path) -> PathBuf {
    let bin = sandbox_bin(root);
    link_script(root, "gates.sh");
    symlink(recorder(), root.join("scripts/scrub-check.sh")).unwrap();
    bin
}

fn gates(root: &Path) -> Output {
    Command::new(root.join("scripts/gates.sh"))
        .env_clear()
        .env("PATH", root.join("bin"))
        .env("CALLS_LOG", root.join("calls.log"))
        .env("GIT_CEILING_DIRECTORIES", root)
        .output()
        .unwrap()
}

fn sandbox_bin(root: &Path) -> PathBuf {
    let bin = root.join("bin");
    fs::create_dir_all(&bin).unwrap();
    for program in ["bash", "dirname", "git", "grep", "sed"] {
        symlink(which(program), bin.join(program)).unwrap();
    }
    symlink(recorder(), bin.join("cargo")).unwrap();
    bin
}
