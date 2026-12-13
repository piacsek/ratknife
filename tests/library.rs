use std::process::ExitCode;

#[test]
fn the_library_exposes_the_binary_entry_point() {
    let _: fn() -> ExitCode = ratknife::main;
}
