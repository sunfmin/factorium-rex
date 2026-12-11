///|
/// The binary built for native: the path of its executable.
async fn binary() -> String {
  let built = @process.run(
    "moon",
    ["build", "--target", "native", "cmd/main"],
    stdout=Collect,
    stderr=Collect,
  )
  let path = built
    .stdout_text()
    .split("\n")
    .filter_map(line => {
      let line = line.trim()
      if line.has_suffix("main.exe") {
        line.split(" ").to_array().last().map(path => path.to_owned())
      } else {
        None
      }
    })
  guard path.next() is Some(path) else {
    fail("`moon build` named no main.exe: \{built.stdout_text()}")
  }
  path
}

///|
/// What the real binary answers `args`: its exit code, stdout and stderr.
async fn run(
  args : Array[String],
  exe? : String,
  extra_env~ : Map[String, String] = {},
) -> (Int32, String, String) {
  let exe = match exe {
    Some(exe) => exe
    None => binary()
  }
  let ran = @process.run(
    exe,
    args,
    extra_env~,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=_ => true,
  )
  (ran.exit_code, ran.stdout_text(), ran.stderr_text())
}

///|
/// Writes an executable fake `rex` script and a real temp git repo.
async fn fake_env(tag : String) -> (String, String, String, String) {
  let dir = "/tmp/factorium-rex-test-\{tag}-\{@async.now()}"
  let repo = "\{dir}/web"
  let wt_root = "\{dir}/worktrees"
  @fs.mkdir(repo, recursive=true, allow_existing=true)
  let _ = @process.run(
    "git",
    ["-C", repo, "init", "-q"],
    stdout=Collect,
    stderr=Collect,
  )
  let _ = @process.run(
    "git",
    ["-C", repo, "config", "user.email", "t@t.test"],
    stdout=Collect,
    stderr=Collect,
  )
  let _ = @process.run(
    "git",
    ["-C", repo, "config", "user.name", "Test"],
    stdout=Collect,
    stderr=Collect,
  )
  @fs.write_text("\{repo}/README.md", "hello\n", create_mode=CreateOrTruncate)
  let _ = @process.run(
    "git",
    ["-C", repo, "add", "."],
    stdout=Collect,
    stderr=Collect,
  )
  let _ = @process.run(
    "git",
    ["-C", repo, "commit", "-q", "-m", "init"],
    stdout=Collect,
    stderr=Collect,
  )
  let script = "\{dir}/fake-rex.sh"
  let close_log = "\{dir}/closed.log"
  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "version "*)
    $|    echo "rex 1.0.1-fake"
    $|    ;;
    $|  "whoami --json")
    $|    echo '{"rex_version":"1.0.1"}'
    $|    ;;
    $|  "ls --json")
    $|    echo '{"sessions":[{"session_id":"session:1","label":"factorium:web"}]}'
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:2"}'
    $|    ;;
    $|  "window new")
    $|    echo '{"window_id":"window:1","block_id":"block:1"}'
    $|    ;;
    $|  "session inspect")
    $|    if [ "$#" -ne 4 ] || [ "${3#-}" != "$3" ] || [ -z "$3" ] || [ "$4" != "--json" ]; then
    $|      echo "invalid session inspect args: $*" >&2
    $|      exit 1
    $|    fi
    $|    echo '{"session_id":"session:1","label":"factorium:web","windows":[{"window_id":"window:1","label":"web#1","focused_block_id":"block:1"}]}'
    $|    ;;
    $|  "block call")
    $|    if [ "$#" -ne 8 ] || [ "$3" != "-s" ] || [ -z "$4" ] || [ "$5" != "-b" ] || [ "$6" != "$4" ]; then
    $|      echo "invalid block call args: $*" >&2
    $|      exit 1
    $|    fi
    $|    handle="$4"
    $|    method="$7"
    $|    case "$method" in
    $|      process)
    $|        case "$handle" in
    $|          *exited*)
    $|            echo '{"last_exit":{"exit_code":0}}'
    $|            ;;
    $|          *missing*)
    $|            echo "Error: block not_found" >&2
    $|            exit 1
    $|            ;;
    $|          *)
    $|            echo '{"last_exit":null,"child":{"pid":1,"user_id":501,"name":"claude","cwd":"\{wt_root}/web/web-1"}}'
    $|            ;;
    $|        esac
    $|        ;;
    $|      program_status)
    $|        case "$handle" in
    $|          *working*)
    $|            echo '{"records":[{"state":"working","updated_at":"2026-12-11T00:00:00Z"}]}'
    $|            ;;
    $|          *)
    $|            echo '{"records":[{"state":"idle","updated_at":"2026-12-11T00:00:00Z"}]}'
    $|            ;;
    $|        esac
    $|        ;;
    $|      format)
    $|        printf '%s\{"\\n"}' '{"content":"line1\{"\\n"}line2\{"\\n"}"}'
    $|        ;;
    $|      *)
    $|        echo "Error: block has no method $method" >&2
    $|        exit 1
    $|        ;;
    $|    esac
    $|    ;;
    $|  "block close")
    $|    if [ "$#" -ne 5 ] || [ "$3" != "-s" ] || [ "${4#-}" != "$4" ] || [ -z "$4" ] || [ "$5" != "$4" ]; then
    $|      echo "invalid block close args: $*" >&2
    $|      exit 1
    $|    fi
    $|    echo "$4" >> "\{close_log}"
    $|    exit 0
    $|    ;;
    $|  "send "*)
    $|    if [ "$#" -ne 6 ] || [ "$2" != "-s" ] || [ -z "$3" ] || [ "$4" != "-b" ] || [ "$5" != "$3" ]; then
    $|      echo "invalid send args: $*" >&2
    $|      exit 1
    $|    fi
    $|    exit 0
    $|    ;;
    $|  "send-key "*)
    $|    if [ "$#" -ne 6 ] || [ "$2" != "-s" ] || [ -z "$3" ] || [ "$4" != "-b" ] || [ "$5" != "$3" ] || [ -z "$6" ]; then
    $|      echo "invalid send-key args: $*" >&2
    $|      exit 1
    $|    fi
    $|    exit 0
    $|    ;;
    $|  *)
    $|    echo "unexpected: $*" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|
  @fs.write_text(script, body, create_mode=CreateOrTruncate, permission=0o755)
  (dir, script, repo, wt_root)
}

///|
async test "doctor answers empty findings when git and rex run, exit 0" {
  let (dir, script, _, wt_root) = fake_env("doctor")
  let (code, out, err) = run(["doctor"], extra_env={
    "FACTORIUM_REX_BIN": script,
    "FACTORIUM_REX_WORKTREES": wt_root,
  })
  @fs.remove(dir, recursive=true, allow_missing=true)
  assert_eq((code, err), (0, ""))
  assert_eq(@json.parse(out), { "findings": [] })
}

///|
async test "worktree and terminal commands round-trip against real git and fake rex" {
  let exe = binary()
  let (dir, script, repo, wt_root) = fake_env("full")
  let env = {
    "FACTORIUM_REX_BIN": script,
    "FACTORIUM_REX_WORKTREES": wt_root,
    "FACTORIUM_REX_SERVER": "local-test",
  }

  let (c1, o1, e1) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "web#1", "--branch", "wt-1",
      "--rev", "HEAD", "--comment", "first",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c1, e1), (0, ""))
  let created : @core.Answer = @json.from_json(@json.parse(o1))
  guard created is WorktreeCreated(path=wt_path) else {
    fail("expected WorktreeCreated, got \{o1}")
  }
  assert_true(@fs.exists(wt_path))

  let (c2, o2, _) = run(["worktree", "list"], exe~, extra_env=env)
  assert_eq(c2, 0)
  assert_eq(@json.parse(o2), {
    "worktrees": [
      { "path": ToJson::to_json(wt_path), "name": "web#1", "comment": "first" },
    ],
  })

  let (c3, o3, _) = run(
    [
      "worktree", "set", "--path", wt_path, "--name", "web#2", "--comment", "upd",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq(c3, 0)
  assert_eq(@json.parse(o3), { "ok": true })

  let (c4, o4, _) = run(
    [
      "terminal", "open", "--dir", wt_path, "--title", "web#1", "--command", "claude",
      "--group", "factorium:web",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq(c4, 0)
  assert_eq(@json.parse(o4), { "handle": "block:1" })

  let (c5, o5, _) = run(
    ["terminal", "ready", "--handle", "block:1", "--timeout", "5"],
    exe~,
    extra_env=env,
  )
  assert_eq(c5, 0)
  assert_eq(@json.parse(o5), { "ok": true })

  let (c6, o6, _) = run(
    ["terminal", "deliver", "--handle", "block:working", "--text", "go"],
    exe~,
    extra_env=env,
  )
  assert_eq(c6, 0)
  assert_eq(@json.parse(o6), { "delivery": "submitted" })

  let (c6b, o6b, _) = run(
    ["terminal", "send", "--handle", "block:1", "--text", "hi"],
    exe~,
    extra_env=env,
  )
  assert_eq(c6b, 0)
  assert_eq(@json.parse(o6b), { "ok": true })

  let (c6c, o6c, _) = run(
    ["terminal", "press", "--handle", "block:1", "--key", "q"],
    exe~,
    extra_env=env,
  )
  assert_eq(c6c, 0)
  assert_eq(@json.parse(o6c), { "ok": true })

  let (c7, o7, _) = run(
    ["terminal", "screen", "--handle", "block:1"],
    exe~,
    extra_env=env,
  )
  assert_eq(c7, 0)
  assert_eq(@json.parse(o7), {
    "status": "running",
    "lines": ["line1", "line2"],
  })

  let (c8, o8, _) = run(
    ["terminal", "screen", "--handle", "block:exited"],
    exe~,
    extra_env=env,
  )
  assert_eq(c8, 0)
  assert_eq(@json.parse(o8), { "status": "exited" })

  let (c9, o9, _) = run(
    ["terminal", "screen", "--handle", "block:missing"],
    exe~,
    extra_env=env,
  )
  assert_eq(c9, 0)
  assert_eq(@json.parse(o9), { "status": "exited" })

  let (c10, o10, _) = run(["terminal", "list"], exe~, extra_env=env)
  assert_eq(c10, 0)
  assert_eq(@json.parse(o10), {
    "terminals": [{ "handle": "block:1", "title": "web#1" }],
  })

  let (c11, o11, _) = run(
    ["terminal", "close", "--handle", "block:1"],
    exe~,
    extra_env=env,
  )
  assert_eq(c11, 0)
  assert_eq(@json.parse(o11), { "ok": true })

  let (c11b, o11b, _) = run(
    ["worktree", "clear", "--path", wt_path],
    exe~,
    extra_env=env,
  )
  assert_eq(c11b, 0)
  assert_eq(@json.parse(o11b), { "ok": true })
  assert_eq(@fs.read_text("\{dir}/closed.log"), "block:1\nblock:1\n")

  let (c12, o12, _) = run(
    ["worktree", "remove", "--path", wt_path],
    exe~,
    extra_env=env,
  )
  assert_eq(c12, 0)
  assert_eq(@json.parse(o12), { "ok": true })
  assert_false(@fs.exists(wt_path))

  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async fn fake_run_env(tag : String) -> (String, String, String) {
  let dir = "/tmp/factorium-rex-run-test-\{tag}-\{@async.now()}"
  let wt_root = "\{dir}/worktrees"
  @fs.mkdir(wt_root, recursive=true, allow_existing=true)
  let script = "\{dir}/fake-rex-run.sh"
  let close_log = "\{dir}/closed.log"
  let open_log = "\{dir}/opened.log"
  let polled_flag = "\{dir}/polled.flag"
  let release_flag = "\{dir}/release.flag"
  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "ls --json")
    $|    echo '{"sessions":[{"session_id":"session:1","label":"factorium:web"}]}'
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:2"}'
    $|    ;;
    $|  "window new")
    $|    # Verify required flags for terminal run:
    $|    # window new -s <sid> <title> -c <dir> --focus=false --keep-open --json -- /bin/sh -c <wrapper> _ <cmd>
    $|    title="$5"
    $|    has_focus_false=0
    $|    has_keep_open=0
    $|    has_osc=0
    $|    for arg in "$@"; do
    $|      if [ "$arg" = "--focus=false" ]; then has_focus_false=1; fi
    $|      if [ "$arg" = "--keep-open" ]; then has_keep_open=1; fi
    $|      case "$arg" in
    $|        *"7501;state=working:app=factorium"*) has_osc=1 ;;
    $|      esac
    $|    done
    $|    if [ "$has_focus_false" -ne 1 ] || [ "$has_keep_open" -ne 1 ] || [ "$has_osc" -ne 1 ]; then
    $|      echo "missing required terminal run flags: $*" >&2
    $|      exit 1
    $|    fi
    $|    echo "$title" >> "\{open_log}"
    $|    printf '{"window_id":"window:%s","block_id":"block:%s"}\{"\\n"}' "$title" "$title"
    $|    ;;
    $|  "session inspect")
    $|    echo '{"session_id":"session:1","label":"factorium:web","windows":[{"window_id":"window:worker","label":"web#1","focused_block_id":"block:worker"},{"window_id":"window:run-live","label":"run-live","focused_block_id":"block:run-live"}]}'
    $|    ;;
    $|  "block call")
    $|    handle="$4"
    $|    method="$7"
    $|    case "$method" in
    $|      process)
    $|        case "$handle" in
    $|          block:run-ok)
    $|            echo '{"last_exit":{"exit_code":0}}'
    $|            ;;
    $|          block:run-ctrlc)
    $|            echo '{"last_exit":{"exit_code":130,"error":"exit status 130"}}'
    $|            ;;
    $|          block:run-signal)
    $|            echo '{"last_exit":{"exit_code":-1,"error":"signal: interrupt"}}'
    $|            ;;
    $|          block:run-closed)
    $|            echo "Error: block not_found" >&2
    $|            exit 1
    $|            ;;
    $|          block:run-timeout)
    $|            echo '{"last_exit":null,"child":{"pid":1,"user_id":501,"name":"sh","cwd":"/tmp"}}'
    $|            ;;
    $|          block:run-live)
    $|            touch "\{polled_flag}"
    $|            if [ -f "\{release_flag}" ]; then
    $|              echo '{"last_exit":{"exit_code":0}}'
    $|            else
    $|              echo '{"last_exit":null,"child":{"pid":2,"user_id":501,"name":"sh","cwd":"/tmp"}}'
    $|            fi
    $|            ;;
    $|          *)
    $|            echo "unexpected handle: $handle" >&2
    $|            exit 1
    $|            ;;
    $|        esac
    $|        ;;
    $|      format)
    $|        printf '{"content":"out:%s%s"}\{"\\n"}' "$handle" '\{"\\n"}'
    $|        ;;
    $|      *)
    $|        echo "unexpected method: $method" >&2
    $|        exit 1
    $|        ;;
    $|    esac
    $|    ;;
    $|  "block close")
    $|    if [ "$#" -ne 5 ] || [ "$3" != "-s" ] || [ -z "$4" ] || [ "$5" != "$4" ]; then
    $|      echo "invalid block close args: $*" >&2
    $|      exit 1
    $|    fi
    $|    echo "$4" >> "\{close_log}"
    $|    exit 0
    $|    ;;
    $|  *)
    $|    echo "unexpected: $*" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|
  @fs.write_text(script, body, create_mode=CreateOrTruncate, permission=0o755)
  (dir, script, wt_root)
}

///|
async test "terminal run handles exit codes, tab close, timeout, and terminal list exclusion" {
  let exe = binary()
  let (dir, script, wt_root) = fake_run_env("cases")
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }

  // 1. Normal exit 0: captures output and closes block.
  let (c1, o1, e1) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "run-ok", "--command", "echo hi",
      "--group", "factorium:web",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c1, e1), (0, ""))
  assert_eq(@json.parse(o1), {
    "exit_code": 0,
    "timed_out": false,
    "output": "out:block:run-ok\n",
  })

  // 2. Non-zero exit (Ctrl+C -> 130): returns promptly with exit_code 130.
  let (c2, o2, e2) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "run-ctrlc", "--command", "sleep 60",
      "--group", "factorium:web",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c2, e2), (0, ""))
  assert_eq(@json.parse(o2), {
    "exit_code": 130,
    "timed_out": false,
    "output": "out:block:run-ctrlc\n",
  })

  // 3. Signal exit (Rex exit_code -1 -> null): returns exit_code null, timed_out false.
  let (c3, o3, e3) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "run-signal", "--command", "sleep 60",
      "--group", "factorium:web",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c3, e3), (0, ""))
  assert_eq(@json.parse(o3), {
    "exit_code": Json::null(),
    "timed_out": false,
    "output": "out:block:run-signal\n",
  })

  // 4. User closed tab (block not_found): returns promptly with null exit_code, timed_out false.
  let (c4, o4, e4) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "run-closed", "--command", "sleep 60",
      "--group", "factorium:web",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c4, e4), (0, ""))
  assert_eq(@json.parse(o4), {
    "exit_code": Json::null(),
    "timed_out": false,
    "output": "",
  })

  // 5. Timeout: captures output, closes block, returns timed_out: true.
  let (c5, o5, e5) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "run-timeout", "--command", "sleep 60",
      "--group", "factorium:web", "--timeout", "1",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c5, e5), (0, ""))
  assert_eq(@json.parse(o5), {
    "exit_code": Json::null(),
    "timed_out": true,
    "output": "out:block:run-timeout\n",
  })

  // 6. Active transient run block is excluded from `terminal list` while running,
  // and its tracking file is removed once it finishes.
  @async.with_task_group(group => {
    let run_task = group.spawn(async fn() {
      run(
        [
          "terminal", "run", "--dir", dir, "--title", "run-live", "--command", "gate",
          "--group", "factorium:web", "--timeout", "10",
        ],
        exe~,
        extra_env=env,
      )
    })
    let polled_flag = "\{dir}/polled.flag"
    let wait_deadline = @async.now() + 5000L
    while !@fs.exists(polled_flag) && @async.now() < wait_deadline {
      @async.sleep(50)
    }
    assert_true(@fs.exists(polled_flag))
    let (cl, ol, el) = run(["terminal", "list"], exe~, extra_env=env)
    assert_eq((cl, el), (0, ""))
    assert_eq(@json.parse(ol), {
      "terminals": [{ "handle": "block:worker", "title": "web#1" }],
    })
    @fs.write_text("\{dir}/release.flag", "go", create_mode=CreateOrTruncate)
    let (c6, o6, e6) = run_task.wait()
    assert_eq((c6, e6), (0, ""))
    assert_eq(@json.parse(o6), {
      "exit_code": 0,
      "timed_out": false,
      "output": "out:block:run-live\n",
    })
  })

  // All closed blocks match the expected order (run-closed was already gone, so not closed).
  assert_eq(
    @fs.read_text("\{dir}/closed.log"),
    "block:run-ok\nblock:run-ctrlc\nblock:run-signal\nblock:run-timeout\nblock:run-live\n",
  )

  // All transient run markers were cleaned up.
  let remaining_runs = @fs.readdir("\{wt_root}/.runs")
  assert_eq(remaining_runs.length(), 0)

  // 7. Usage validation: invalid --timeout returns exit 2.
  let (cu, ou, eu) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "bad", "--command", "true", "--timeout",
      "0",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((cu, eu), (2, ""))
  let refused : @core.Answer = @json.from_json(@json.parse(ou))
  guard refused is Refused(faults~, ..) && faults.length() == 1 else {
    fail("expected Refused, got \{ou}")
  }
  assert_eq(faults[0].code, Usage)

  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "--version names the binary and its stamped version" {
  let (code, out, err) = run(["--version"])
  assert_eq((code, err), (0, ""))
  assert_true(out.has_prefix("\{@core.binary} 0.1.0"), msg=out)
}

///|
async test "--help answers the manual's index" {
  let (code, out, err) = run(["--help"])
  assert_eq((code, err), (0, ""))
  assert_eq(out, manual().index())
}

///|
async test "a command there is not is refused: usage, exit 2" {
  let (code, out, err) = run(["nosuch"])
  assert_eq((code, err), (2, ""))
  let answer : @core.Answer = @json.from_json(@json.parse(out))
  guard answer is Refused(faults~, ..) && faults.length() == 1 else {
    fail("not one fault: \{out}")
  }
  assert_eq(faults[0].code, Usage)
}

///|
test "the manual is whole" {
  @help.check(manual())
}
