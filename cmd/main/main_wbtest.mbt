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
  let events_log = "\{dir}/events.log"
  let send_log = "\{dir}/send.bin"
  let chunk_tmp = "\{dir}/chunk.tmp"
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
    $|    if [ "$3" != "-s" ] || [ "$4" != "session:1" ]; then
    $|      echo "unexpected session for window new: $*" >&2
    $|      exit 1
    $|    fi
    $|    for arg in "$@"; do
    $|      if [ "$arg" = "--keep-open" ]; then
    $|        echo "unexpected --keep-open on terminal open: $*" >&2
    $|        exit 1
    $|      fi
    $|    done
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
    $|        state=idle
    $|        case "$handle" in
    $|          *working*) state=working ;;
    $|          *interrupt*) grep -q '^KEY:enter$' "\{events_log}" 2>/dev/null && state=working ;;
    $|        esac
    $|        printf '{"records":[{"state":"%s","updated_at":"2026-12-11T00:00:00Z"}]}\{"\\n"}' "$state"
    $|        ;;
    $|      modes)
    $|        bp=true
    $|        case "$handle" in
    $|          *plain*) bp=false ;;
    $|          *modeserr*) exit 1 ;;
    $|        esac
    $|        printf '{"modes":[{"name":"bracketed_paste","number":2004,"set":%s}]}\{"\\n"}' "$bp"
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
    $|    if [ "$2" != "-s" ] || [ -z "$3" ] || [ "$4" != "-b" ] || [ "$5" != "$3" ]; then
    $|      echo "invalid send args: $*" >&2
    $|      exit 1
    $|    fi
    $|    if [ "$#" -eq 5 ]; then
    $|      cat > "\{chunk_tmp}"
    $|      n=$(wc -c < "\{chunk_tmp}" | tr -d ' ')
    $|      if [ "$n" -gt 512 ]; then
    $|        echo "send chunk exceeded 512 bytes: $n" >&2
    $|        exit 1
    $|      fi
    $|      cat "\{chunk_tmp}" >> "\{send_log}"
    $|      echo "STDIN:$n" >> "\{events_log}"
    $|    elif [ "$#" -eq 6 ]; then
    $|      echo "RAW:$6" >> "\{events_log}"
    $|    else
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
    $|    echo "KEY:$6" >> "\{events_log}"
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
  @fs.mkdir(dir, recursive=true, allow_existing=true)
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
    $|    if [ "$3" != "-s" ] || [ "$4" != "session:1" ]; then
    $|      echo "unexpected session for window new: $*" >&2
    $|      exit 1
    $|    fi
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

  // 1-5. Normal exit, Ctrl+C (130), signal (-1 -> null), tab close (not_found), timeout.
  let cases : Array[(String, String, String?, Json)] = [
    (
      "run-ok",
      "echo hi",
      None,
      { "exit_code": 0, "timed_out": false, "output": "out:block:run-ok\n" },
    ),
    (
      "run-ctrlc",
      "sleep 60",
      None,
      {
        "exit_code": 130,
        "timed_out": false,
        "output": "out:block:run-ctrlc\n",
      },
    ),
    (
      "run-signal",
      "sleep 60",
      None,
      {
        "exit_code": Json::null(),
        "timed_out": false,
        "output": "out:block:run-signal\n",
      },
    ),
    (
      "run-closed",
      "sleep 60",
      None,
      { "exit_code": Json::null(), "timed_out": false, "output": "" },
    ),
    (
      "run-timeout",
      "sleep 60",
      Some("1"),
      {
        "exit_code": Json::null(),
        "timed_out": true,
        "output": "out:block:run-timeout\n",
      },
    ),
  ]
  for c in cases {
    let args : Array[String] = [
      "terminal",
      "run",
      "--dir",
      dir,
      "--title",
      c.0,
      "--command",
      c.1,
      "--group",
      "factorium:web",
    ]
    if c.2 is Some(secs) {
      args.push("--timeout")
      args.push(secs)
    }
    let (code, out, err) = run(args, exe~, extra_env=env)
    assert_eq((code, err), (0, ""))
    assert_eq(@json.parse(out), c.3)
  }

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
    let orphan_marker = "\{wt_root}/.runs/block-orphan"
    @fs.write_text(orphan_marker, "block:orphan", create_mode=CreateOrTruncate)
    let (cl, ol, el) = run(["terminal", "list"], exe~, extra_env=env)
    assert_eq((cl, el), (0, ""))
    assert_eq(@json.parse(ol), {
      "terminals": [{ "handle": "block:worker", "title": "web#1" }],
    })
    assert_false(@fs.exists(orphan_marker))
    @fs.write_text("\{dir}/release.flag", "go", create_mode=CreateOrTruncate)
    let (c6, o6, e6) = run_task.wait()
    assert_eq((c6, e6), (0, ""))
    assert_eq(@json.parse(o6), {
      "exit_code": 0,
      "timed_out": false,
      "output": "out:block:run-live\n",
    })
  })

  // All closed blocks match the expected order (run-closed was already gone, so not closed;
  // block:orphan had no pid, so terminal list swept and closed it).
  assert_eq(
    @fs.read_text("\{dir}/closed.log"),
    "block:run-ok\nblock:run-ctrlc\nblock:run-signal\nblock:run-timeout\nblock:orphan\nblock:run-live\n",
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
async test "terminal deliver and send preserve >2KB UTF-8 payloads atomically before Enter" {
  let exe = binary()
  let (dir, script, _, wt_root) = fake_env("utf8send")
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let events_log = "\{dir}/events.log"
  let send_log = "\{dir}/send.bin"
  async fn read_events() -> Array[String] {
    @fs.read_text(events_log)
    .trim()
    .split("\n")
    .map(v => v.to_owned())
    .to_array()
  }

  let msg = "─".repeat(320) +
    "\nMin:                                                 12.50µs | Max:                                                393.66ms\n" +
    "• item … embedded \u{1b}[201~ marker\n" +
    "Z".repeat(1200) +
    "END"
  let sanitized = msg.replace_all(old="\u{1b}[201~", new="")

  // 1. `terminal deliver` with `--interrupt` on a bracketed-paste terminal.
  let t0 = @async.now()
  let (c1, o1, e1) = run(
    [
      "terminal", "deliver", "--handle", "block:interrupt", "--interrupt", "X", "--text",
      msg,
    ],
    exe~,
    extra_env=env,
  )
  let elapsed = @async.now() - t0
  assert_eq((c1, e1), (0, ""))
  assert_eq(@json.parse(o1), { "delivery": "submitted" })
  assert_true(elapsed >= 50L)
  assert_eq(@fs.read_text(send_log), "\u{1b}[200~" + sanitized + "\u{1b}[201~")
  let ev1 = read_events()
  assert_eq(ev1[0], "RAW:X")
  assert_eq(ev1.last(), Some("KEY:enter"))
  assert_true(ev1.length() > 6)

  // 2. `terminal send` on a non-bracketed terminal delivers unbracketed chunks intact.
  @fs.remove(send_log, allow_missing=true)
  @fs.remove(events_log, allow_missing=true)
  let (c2, o2, e2) = run(
    ["terminal", "send", "--handle", "block:plain", "--text", msg],
    exe~,
    extra_env=env,
  )
  assert_eq((c2, e2), (0, ""))
  assert_eq(@json.parse(o2), { "ok": true })
  assert_eq(@fs.read_text(send_log), msg)
  let ev2 = read_events()
  assert_eq(ev2.last(), Some("KEY:enter"))
  assert_true(ev2.length() > 5)

  // 3. `terminal send` falls back to unbracketed when the `modes` query fails.
  @fs.remove(send_log, allow_missing=true)
  @fs.remove(events_log, allow_missing=true)
  let (cm, om, em) = run(
    ["terminal", "send", "--handle", "block:modeserr", "--text", "hi"],
    exe~,
    extra_env=env,
  )
  assert_eq((cm, em), (0, ""))
  assert_eq(@json.parse(om), { "ok": true })
  assert_eq(@fs.read_text(send_log), "hi")
  assert_eq(read_events(), ["STDIN:2", "KEY:enter"])

  // 4. `terminal press` stays raw and unbracketed without Enter.
  @fs.remove(events_log, allow_missing=true)
  let (c3, o3, e3) = run(
    ["terminal", "press", "--handle", "block:1", "--key", "q"],
    exe~,
    extra_env=env,
  )
  assert_eq((c3, e3), (0, ""))
  assert_eq(@json.parse(o3), { "ok": true })
  assert_eq(@fs.read_text(events_log), "RAW:q\n")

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
async test "terminal run closes block and removes marker on SIGTERM, SIGINT, SIGHUP" {
  let exe = binary()
  let (dir, script, wt_root) = fake_run_env("signals")
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let polled_flag = "\{dir}/polled.flag"
  let close_log = "\{dir}/closed.log"

  for sig in ["TERM", "INT", "HUP"] {
    @fs.remove(polled_flag, allow_missing=true)
    @fs.remove(close_log, allow_missing=true)
    let mut stdout_text = ""
    @async.with_task_group(group => {
      let proc = @process.spawn(
        group,
        exe,
        [
          "terminal", "run", "--dir", dir, "--title", "run-live", "--command", "sleep 60",
          "--group", "factorium:web", "--timeout", "30",
        ],
        extra_env=env,
        stdin=Empty,
        stdout=Collect,
        stderr=Collect,
        accepted_exit_code=_ => true,
      )
      let reader = group.spawn(async fn() {
        defer proc.stdout.close()
        proc.stdout.text.read_all()
      })
      let deadline = @async.now() + 5000L
      while !@fs.exists(polled_flag) && @async.now() < deadline {
        @async.sleep(25)
      }
      assert_true(@fs.exists(polled_flag))
      let marker_path = "\{wt_root}/.runs/block-run-live"
      assert_true(@fs.exists(marker_path))
      let marker_raw = @fs.read_text(marker_path)
      assert_eq(
        @core.parse_run_marker(marker_raw),
        Some({ handle: "block:run-live", pid: Some(proc.pid), }),
      )
      let _ = @process.run(
        "/bin/kill",
        ["-\{sig}", proc.pid.to_string()],
        stdout=Collect,
        stderr=Collect,
      )
      let _ = proc.wait()
      stdout_text = reader.wait()
      proc.stderr.close()
    })
    assert_eq(@json.parse(stdout_text), {
      "exit_code": Json::null(),
      "timed_out": false,
      "output": "",
    })
    assert_eq(@fs.read_text(close_log), "block:run-live\n")
    assert_false(@fs.exists("\{wt_root}/.runs/block-run-live"))
  }

  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "stale run markers are swept and empty checkout sessions are deleted" {
  let exe = binary()
  let dir = "/tmp/factorium-rex-cleanup-test-\{@async.now()}"
  let wt_root = "\{dir}/worktrees"
  let runs = "\{wt_root}/.runs"
  let state_dir = "\{dir}/state"
  for
    d in [
      runs,
      "\{state_dir}/watch",
      "\{state_dir}/x",
      "\{state_dir}/empty",
      "\{state_dir}/stale",
    ] {
    @fs.mkdir(d, recursive=true, allow_existing=true)
  }
  let close_log = "\{dir}/closed.log"
  let kill_log = "\{dir}/killed.log"
  let script = "\{dir}/fake-rex-cleanup.sh"

  // State files `state_dir/<session>/<block>` represent live blocks; `block close` removes them.
  for
    pair in [
      ("watch", "watch-1"),
      ("x", "x-1"),
      ("stale", "dead-1"),
      ("stale", "legacy-1"),
      ("stale", "alive-1"),
    ] {
    @fs.write_text(
      "\{state_dir}/\{pair.0}/\{pair.1}",
      pair.1,
      create_mode=CreateOrTruncate,
    )
  }

  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "ls --json")
    $|    echo '{"sessions":[{"session_id":"session:watch","label":"factorium"},{"session_id":"session:x","label":"factorium:x"},{"session_id":"session:empty","label":"factorium:empty"},{"session_id":"session:stale","label":"factorium:stale"}]}'
    $|    ;;
    $|  "session inspect")
    $|    key="${3#session:}"
    $|    label="factorium:$key"
    $|    [ "$key" = "watch" ] && label="factorium"
    $|    wins=""
    $|    for f in "\{state_dir}/$key"/*; do
    $|      [ -f "$f" ] || continue
    $|      b=$(basename "$f")
    $|      wins="${wins}"'{"window_id":"w:'"$b"'","label":"'"$b"'","focused_block_id":"block:'"$b"'"},'
    $|    done
    $|    wins="${wins%,}"
    $|    if [ -n "$wins" ]; then
    $|      printf '{"session_id":"%s","label":"%s","windows":[%s]}\{"\\n"}' "$3" "$label" "$wins"
    $|    else
    $|      printf '{"session_id":"%s","label":"%s"}\{"\\n"}' "$3" "$label"
    $|    fi
    $|    ;;
    $|  "window new")
    $|    echo '{"window_id":"w:run","block_id":"block:run-once"}'
    $|    ;;
    $|  "block call")
    $|    case "$7" in
    $|      process) echo '{"last_exit":{"exit_code":0}}' ;;
    $|      format) echo '{"content":"done"}' ;;
    $|    esac
    $|    ;;
    $|  "block close")
    $|    echo "$4" >> "\{close_log}"
    $|    rm -f "\{state_dir}"/*/"${4#block:}"
    $|    exit 0
    $|    ;;
    $|  "session kill")
    $|    echo "$3" >> "\{kill_log}"
    $|    exit 0
    $|    ;;
    $|  *)
    $|    echo "unexpected: $*" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|
  @fs.write_text(script, body, create_mode=CreateOrTruncate, permission=0o755)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }

  // Obtain a guaranteed-dead pid by running `/usr/bin/true` to completion.
  let mut dead_pid = 0
  @async.with_task_group(group => {
    let p = @process.spawn(
      group,
      "/usr/bin/true",
      [],
      stdin=Empty,
      stdout=Discard,
      stderr=Discard,
    )
    dead_pid = p.pid
    let _ = p.wait()
  })

  // Hold a live child process to represent an active `terminal run` owner.
  @async.with_task_group(group => {
    let alive = @process.spawn(
      group,
      "/bin/sleep",
      ["30"],
      stdin=Empty,
      stdout=Discard,
      stderr=Discard,
      no_wait=true,
    )
    @fs.write_text(
      "\{runs}/block-dead-1",
      @core.format_run_marker("block:dead-1", dead_pid),
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{runs}/block-legacy-1",
      "block:legacy-1",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{runs}/block-alive-1",
      @core.format_run_marker("block:alive-1", alive.pid),
      create_mode=CreateOrTruncate,
    )

    // 1. `terminal list` sweeps dead-pid and no-pid markers, keeps live-pid marker,
    // and deletes already-empty `factorium:empty` session.
    let (cl, ol, el) = run(["terminal", "list"], exe~, extra_env=env)
    assert_eq((cl, el), (0, ""))
    assert_eq(@json.parse(ol), {
      "terminals": [
        { "handle": "block:watch-1", "title": "watch-1" },
        { "handle": "block:x-1", "title": "x-1" },
      ],
    })
    assert_false(@fs.exists("\{runs}/block-dead-1"))
    assert_false(@fs.exists("\{runs}/block-legacy-1"))
    assert_true(@fs.exists("\{runs}/block-alive-1"))
    let closed_after_list = @fs.read_text(close_log)
    assert_true(closed_after_list.contains("block:dead-1"))
    assert_true(closed_after_list.contains("block:legacy-1"))
    assert_false(closed_after_list.contains("block:alive-1"))
    assert_eq(@fs.read_text(kill_log), "session:empty\n")

    // 2. Closing the last block of `factorium:x` deletes `session:x`.
    @fs.remove(kill_log, allow_missing=true)
    let (cx, ox, ex) = run(
      ["terminal", "close", "--handle", "block:x-1"],
      exe~,
      extra_env=env,
    )
    assert_eq((cx, ex), (0, ""))
    assert_eq(@json.parse(ox), { "ok": true })
    let killed_after_x = @fs.read_text(kill_log)
    assert_true(killed_after_x.contains("session:x"))
    assert_false(killed_after_x.contains("session:watch"))

    // 3. Closing the last block of `factorium` (watch) deletes no session for it.
    @fs.remove(kill_log, allow_missing=true)
    let (cw, ow, ew) = run(
      ["terminal", "close", "--handle", "block:watch-1"],
      exe~,
      extra_env=env,
    )
    assert_eq((cw, ew), (0, ""))
    assert_eq(@json.parse(ow), { "ok": true })
    let killed_after_w = @fs.read_text(kill_log) catch { _ => "" }
    assert_false(killed_after_w.contains("session:watch"))

    alive.cancel()
  })

  // 4. Once `alive` is gone, `terminal run` sweeps its now-stale marker, deletes
  // the emptied `session:stale`, and deletes `session:x` when the run finishes.
  @fs.remove(close_log, allow_missing=true)
  @fs.remove(kill_log, allow_missing=true)
  let (cr, or_, er) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "once", "--command", "true", "--group",
      "factorium:x",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((cr, er), (0, ""))
  assert_eq(@json.parse(or_), {
    "exit_code": 0,
    "timed_out": false,
    "output": "done",
  })
  assert_false(@fs.exists("\{runs}/block-alive-1"))
  let closed_after_run = @fs.read_text(close_log)
  assert_true(closed_after_run.contains("block:alive-1"))
  assert_true(closed_after_run.contains("block:run-once"))
  let killed_after_run = @fs.read_text(kill_log)
  assert_true(killed_after_run.contains("session:stale"))
  assert_true(killed_after_run.contains("session:x"))
  assert_false(killed_after_run.contains("session:watch"))

  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "terminal run and worktree clear handle retries, errors, failed closes, and session pruning" {
  let exe = binary()
  let dir = "/tmp/factorium-rex-mutants-test-\{@async.now()}"
  let wt_root = "\{dir}/worktrees"
  let wt_path = "\{wt_root}/web/web-1"
  let state_dir = "\{dir}/state"
  for d in ["\{state_dir}/wt", "\{state_dir}/watch"] {
    @fs.mkdir(d, recursive=true, allow_existing=true)
  }
  @fs.write_text("\{state_dir}/wt/wt-1", "wt-1", create_mode=CreateOrTruncate)
  let retry_flag = "\{dir}/retry-once.flag"
  let close_log = "\{dir}/closed.log"
  let kill_log = "\{dir}/killed.log"
  let inspect_log = "\{dir}/inspected.log"
  let script = "\{dir}/fake-rex-mutants.sh"
  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "ls --json")
    $|    if [ -f "\{retry_flag}" ]; then
    $|      echo '{"sessions":[{"session_id":"session:watch","label":"factorium"},{"session_id":"session:wt","label":"factorium:wt"}]}'
    $|    else
    $|      echo '{"sessions":[{"session_id":"session:watch","label":"factorium"},{"session_id":"session:wt","label":"factorium:wt"},{"session_id":"session:stale-retry","label":"factorium:retry"}]}'
    $|    fi
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:fresh-retry"}'
    $|    ;;
    $|  "window new")
    $|    sid="$4"
    $|    title="$5"
    $|    if [ "$sid" = "session:stale-retry" ]; then
    $|      touch "\{retry_flag}"
    $|      echo "Error: session not_found" >&2
    $|      exit 1
    $|    fi
    $|    printf '{"window_id":"w:%s","block_id":"block:%s"}\{"\\n"}' "$title" "$title"
    $|    ;;
    $|  "session inspect")
    $|    echo "$3" >> "\{inspect_log}"
    $|    key="${3#session:}"
    $|    if [ "$key" = "wt" ] && [ -f "\{state_dir}/wt/wt-1" ]; then
    $|      echo '{"session_id":"session:wt","label":"factorium:wt","windows":[{"window_id":"w:wt-1","label":"wt-1","focused_block_id":"block:wt-1"}]}'
    $|    elif [ "$key" = "watch" ]; then
    $|      echo '{"session_id":"session:watch","label":"factorium"}'
    $|    else
    $|      printf '{"session_id":"%s","label":"factorium:%s"}\{"\\n"}' "$3" "$key"
    $|    fi
    $|    ;;
    $|  "block call")
    $|    handle="$4"
    $|    method="$7"
    $|    case "$method" in
    $|      process)
    $|        case "$handle" in
    $|          block:proc-err)
    $|            echo "Error: daemon busy" >&2
    $|            exit 1
    $|            ;;
    $|          block:wt-1)
    $|            echo '{"last_exit":null,"child":{"pid":1,"user_id":501,"name":"sh","cwd":"\{wt_path}"}}'
    $|            ;;
    $|          block:close-fail|block:watch-run)
    $|            echo '{"last_exit":{"exit_code":0}}'
    $|            ;;
    $|          *)
    $|            echo "unexpected process handle: $handle" >&2
    $|            exit 1
    $|            ;;
    $|        esac
    $|        ;;
    $|      format)
    $|        echo '{"content":"ok"}'
    $|        ;;
    $|      *)
    $|        echo "unexpected method: $method" >&2
    $|        exit 1
    $|        ;;
    $|    esac
    $|    ;;
    $|  "block close")
    $|    if [ "$4" = "block:close-fail" ]; then
    $|      echo "Error: daemon unreachable" >&2
    $|      exit 1
    $|    fi
    $|    echo "$4" >> "\{close_log}"
    $|    rm -f "\{state_dir}"/*/"${4#block:}"
    $|    exit 0
    $|    ;;
    $|  "session kill")
    $|    echo "$3" >> "\{kill_log}"
    $|    exit 0
    $|    ;;
    $|  *)
    $|    echo "unexpected: $*" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|
  @fs.write_text(script, body, create_mode=CreateOrTruncate, permission=0o755)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }

  // 1. `open_window` retries once when `window new` fails with not_found for a stale session.
  let (c1, o1, e1) = run(
    [
      "terminal", "open", "--dir", dir, "--title", "retry", "--command", "true",
      "--group", "factorium:retry",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c1, e1), (0, ""))
  assert_eq(@json.parse(o1), { "handle": "block:retry" })
  assert_true(@fs.exists(retry_flag))

  // 2. `terminal run` still closes the block and removes its marker on a process-query error.
  let (c2, o2, e2) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "proc-err", "--command", "true",
      "--group", "factorium:wt",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c2, e2), (1, ""))
  let refused : @core.Answer = @json.from_json(@json.parse(o2))
  guard refused is Refused(faults~, ..) && faults.length() == 1 else {
    fail("expected Refused, got \{o2}")
  }
  assert_eq(faults[0].code, Backend)
  assert_true(@fs.read_text(close_log).contains("block:proc-err"))
  assert_false(@fs.exists("\{wt_root}/.runs/block-proc-err"))

  // 3. `terminal run` keeps the run marker when closing the block fails, so a later sweep can retry.
  let (c3, o3, e3) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "close-fail", "--command", "true",
      "--group", "factorium:wt",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c3, e3), (0, ""))
  assert_eq(@json.parse(o3), {
    "exit_code": 0,
    "timed_out": false,
    "output": "ok",
  })
  assert_true(@fs.exists("\{wt_root}/.runs/block-close-fail"))
  @fs.remove("\{wt_root}/.runs/block-close-fail", allow_missing=true)

  // 4. `terminal run` in the watch session skips `session inspect` during targeted pruning.
  @fs.remove(inspect_log, allow_missing=true)
  let (c4, o4, e4) = run(
    [
      "terminal", "run", "--dir", dir, "--title", "watch-run", "--command", "true",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c4, e4), (0, ""))
  assert_eq(@json.parse(o4), {
    "exit_code": 0,
    "timed_out": false,
    "output": "ok",
  })
  let inspected = @fs.read_text(inspect_log) catch { _ => "" }
  assert_false(inspected.contains("session:watch"))

  // 5. `worktree clear` prunes a checkout session emptied by closing its last terminal.
  @fs.remove(close_log, allow_missing=true)
  @fs.remove(kill_log, allow_missing=true)
  let (c5, o5, e5) = run(
    ["worktree", "clear", "--path", wt_path],
    exe~,
    extra_env=env,
  )
  assert_eq((c5, e5), (0, ""))
  assert_eq(@json.parse(o5), { "ok": true })
  assert_true(@fs.read_text(close_log).contains("block:wt-1"))
  assert_true(@fs.read_text(kill_log).contains("session:wt"))

  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "terminal run --help documents closing the window when ended" {
  let (code, out, err) = run(["terminal", "run", "--help"])
  assert_eq((code, err), (0, ""))
  assert_true(out.contains("closes the window when it finishes or is ended"))
}

///|
test "the manual is whole" {
  @help.check(manual())
}
