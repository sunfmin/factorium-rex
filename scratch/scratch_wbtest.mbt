///|
/// Re-executes this whitebox test binary with a controlled `OS` and `PATH` so
/// `initial_path` is captured fresh at startup and `rm_command` is exercised on
/// every branch of its Windows `rm.exe` lookup without mutating this process's
/// environment or touching the tide-cli skeleton `scratch.mbt`.
async test "rm_command finds rm.exe from initial Windows PATH, skipping empty and missing entries, and falls back to rm" {
  match @env.get_env_var("FACTORIUM_REX_RM_PROBE") {
    Some("found") => {
      let expected = @env.get_env_var("FACTORIUM_REX_RM_EXPECTED").unwrap_or("")
      assert_eq(rm_command(), expected)
      return
    }
    Some("fallback") => {
      assert_eq(rm_command(), "rm")
      return
    }
    _ => ()
  }
  let argv = @env.args()
  guard argv.length() >= 2 else {
    fail("expected test driver args, got \{argv.length()}")
  }
  let self_exe = argv[0]
  let self_args = argv[1:].to_owned()
  with_dir("rm-command", async fn(dir) {
    let missing = "\{dir}/missing"
    let bin = "\{dir}/bin"
    @fs.mkdir(missing, recursive=true)
    @fs.mkdir(bin, recursive=true)
    let rm_exe = "\{bin}/rm.exe"
    @fs.write_text(rm_exe, "")
    let found = @process.run(
      self_exe,
      self_args,
      extra_env={
        "OS": "Windows_NT",
        "PATH": ";\{missing};\{bin}",
        "FACTORIUM_REX_RM_PROBE": "found",
        "FACTORIUM_REX_RM_EXPECTED": rm_exe,
      },
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
    let found_err = found.stderr_text()
    assert_true(
      found.exit_code == 0 &&
      found_err.contains("\"outcome\":\"return\"") &&
      !found_err.contains("\"outcome\":\"error\"") &&
      !found_err.contains("\"outcome\":\"panic\""),
      msg="found probe failed (exit \{found.exit_code}): \{found_err}",
    )
    let fallback = @process.run(
      self_exe,
      self_args,
      extra_env={
        "OS": "Windows_NT",
        "PATH": ";\{missing}",
        "FACTORIUM_REX_RM_PROBE": "fallback",
      },
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
    let fallback_err = fallback.stderr_text()
    assert_true(
      fallback.exit_code == 0 &&
      fallback_err.contains("\"outcome\":\"return\"") &&
      !fallback_err.contains("\"outcome\":\"error\"") &&
      !fallback_err.contains("\"outcome\":\"panic\""),
      msg="fallback probe failed (exit \{fallback.exit_code}): \{fallback_err}",
    )
  })
}
