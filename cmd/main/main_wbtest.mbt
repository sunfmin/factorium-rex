///|
let cached_exe : Ref[String?] = { val: None, }

///|
let build_mutex : @async.Mutex = @async.Mutex()

///|
/// The binary built for native: the path of its executable, cached across tests.
async fn binary() -> String {
  if cached_exe.val is Some(path) {
    return path
  }
  build_mutex.acquire()
  defer build_mutex.release()
  if cached_exe.val is Some(path) {
    return path
  }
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
  cached_exe.val = Some(path)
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
/// Writes an executable fake `rex` script and (when `with_git`) a real temp git repo.
async fn fake_env(
  dir : String,
  with_git~ : Bool = true,
) -> (String, String, String) {
  let repo = "\{dir}/web"
  let wt_root = "\{dir}/worktrees"
  if with_git {
    @fs.mkdir(repo, recursive=true, allow_existing=true)
    let _ = @process.run(
      "git",
      ["-C", repo, "init", "-q", "--template="],
      stdout=Collect,
      stderr=Collect,
    )
    @fs.write_text("\{repo}/README.md", "hello\n", create_mode=CreateOrTruncate)
    let _ = @process.run(
      "git",
      ["-C", repo, "add", "README.md"],
      stdout=Collect,
      stderr=Collect,
    )
    let _ = @process.run(
      "git",
      [
        "-C", repo, "-c", "user.email=t@t.test", "-c", "user.name=Test", "commit",
        "-q", "-m", "init",
      ],
      stdout=Collect,
      stderr=Collect,
    )
  } else {
    @fs.mkdir(dir, recursive=true, allow_existing=true)
  }
  let script = "\{dir}/fake-rex.sh"
  let close_log = "\{dir}/closed.log"
  let events_log = "\{dir}/events.log"
  let send_log = "\{dir}/send.bin"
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
    $|    echo '{"sessions":[{"session_id":"session:1","label":"factorium"}]}'
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:2"}'
    $|    ;;
    $|  "window new")
    $|    if [ "$3" != "-s" ] || [ "$4" != "session:1" ] || [ "$5" != "web" ]; then
    $|      echo "unexpected args for window new: $*" >&2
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
    $|  "block rename")
    $|    exit 0
    $|    ;;
    $|  "session inspect")
    $|    if [ "$#" -ne 4 ] || [ "${3#-}" != "$3" ] || [ -z "$3" ] || [ "$4" != "--json" ]; then
    $|      echo "invalid session inspect args: $*" >&2
    $|      exit 1
    $|    fi
    $|    echo '{"session_id":"session:1","label":"factorium","windows":[{"window_id":"window:other","label":"other","focused_block_id":"block:1","layers":[{"kind":"tiled","layout":{"rect":[0,0,1,1],"block_id":"block:1"},"blocks":[{"block_id":"block:1"}]}]}]}'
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
    $|      n=$(tee -a "\{send_log}" | wc -c)
    $|      if [ "$n" -gt 512 ]; then
    $|        echo "send chunk exceeded 512 bytes: $n" >&2
    $|        exit 1
    $|      fi
    $|      printf 'STDIN:%d\{"\\n"}' "$n" >> "\{events_log}"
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
  (script, repo, wt_root)
}

///|
async test "doctor answers empty findings when git and rex run, exit 0" {
  let dir = @scratch.dir("doctor")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, _, wt_root) = fake_env(dir, with_git=false)
  let (code, out, err) = run(["doctor"], extra_env={
    "FACTORIUM_REX_BIN": script,
    "FACTORIUM_REX_WORKTREES": wt_root,
  })
  assert_eq((code, err), (0, ""))
  assert_eq(@json.parse(out), { "findings": [] })
}

///|
async test "worktree and terminal commands round-trip against real git and fake rex" {
  let exe = binary()
  let dir = @scratch.dir("full")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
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

  let (c11b, o11b, _) = run(
    ["worktree", "clear", "--path", wt_path],
    exe~,
    extra_env=env,
  )
  assert_eq(c11b, 0)
  assert_eq(@json.parse(o11b), { "ok": true })

  let (c11, o11, _) = run(
    ["terminal", "close", "--handle", "block:1"],
    exe~,
    extra_env=env,
  )
  assert_eq(c11, 0)
  assert_eq(@json.parse(o11), { "ok": true })
  assert_eq(@fs.read_text("\{dir}/closed.log"), "block:1\nblock:1\n")

  let (c12, o12, _) = run(
    ["worktree", "remove", "--path", wt_path],
    exe~,
    extra_env=env,
  )
  assert_eq(c12, 0)
  assert_eq(@json.parse(o12), { "ok": true })
  assert_false(@fs.exists(wt_path))
}

///|
async fn fake_run_env(dir : String) -> (String, String) {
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
    $|    echo '{"sessions":[{"session_id":"session:1","label":"factorium"}]}'
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:2"}'
    $|    ;;
    $|  "window new")
    $|    # Verify required flags for terminal run:
    $|    # window new -s <sid> <window_label> -c <dir> --focus=false --keep-open --json -- /bin/sh -c <wrapper> _ <cmd>
    $|    if [ "$3" != "-s" ] || [ "$4" != "session:1" ] || [ "$5" != "web" ]; then
    $|      echo "unexpected args for window new: $*" >&2
    $|      exit 1
    $|    fi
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
    $|    # Extract the command label from the last arg (unused) and return handle from title via block rename, or derive from next-title file.
    $|    title=$(cat "\{dir}/next-title" 2>/dev/null || echo run)
    $|    echo "$title" >> "\{open_log}"
    $|    printf '{"window_id":"window:%s","block_id":"block:%s"}\{"\\n"}' "$title" "$title"
    $|    ;;
    $|  "block rename")
    $|    exit 0
    $|    ;;
    $|  "session inspect")
    $|    echo '{"session_id":"session:1","label":"factorium","windows":[{"window_id":"window:other","label":"other","focused_block_id":"block:worker","layers":[{"kind":"tiled","blocks":[{"block_id":"block:worker"},{"block_id":"block:run-live"}]}]}]}'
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
  (script, wt_root)
}

///|
async test "terminal run handles exit codes, tab close, timeout, and terminal list exclusion" {
  let exe = binary()
  let dir = @scratch.dir("cases")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, wt_root) = fake_run_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let tdir = @scratch.dir("timeout")
  defer @async.protect_from_cancel(() => @scratch.remove(tdir))
  let (tscript, twt_root) = fake_run_env(tdir)
  let tenv = {
    "FACTORIUM_REX_BIN": tscript,
    "FACTORIUM_REX_WORKTREES": twt_root,
  }
  @fs.write_text(
    "\{tdir}/next-title",
    "run-timeout",
    create_mode=CreateOrTruncate,
  )

  // Run the 1s timeout case concurrently with the fast exit/close/list/usage cases.
  @async.with_task_group(outer => {
    let timeout_task = outer.spawn(async fn() {
      run(
        [
          "terminal", "run", "--dir", tdir, "--title", "run-timeout", "--command",
          "sleep 60", "--group", "factorium:web", "--timeout", "1",
        ],
        exe~,
        extra_env=tenv,
      )
    })

    // 1-4. Normal exit, Ctrl+C (130), signal (-1 -> null), tab close (not_found).
    let cases : Array[(String, String, Json)] = [
      (
        "run-ok",
        "echo hi",
        { "exit_code": 0, "timed_out": false, "output": "out:block:run-ok\n" },
      ),
      (
        "run-ctrlc",
        "sleep 60",
        {
          "exit_code": 130,
          "timed_out": false,
          "output": "out:block:run-ctrlc\n",
        },
      ),
      (
        "run-signal",
        "sleep 60",
        {
          "exit_code": Json::null(),
          "timed_out": false,
          "output": "out:block:run-signal\n",
        },
      ),
      (
        "run-closed",
        "sleep 60",
        { "exit_code": Json::null(), "timed_out": false, "output": "" },
      ),
    ]
    for c in cases {
      @fs.write_text("\{dir}/next-title", c.0, create_mode=CreateOrTruncate)
      let (code, out, err) = run(
        [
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
        ],
        exe~,
        extra_env=env,
      )
      assert_eq((code, err), (0, ""))
      assert_eq(@json.parse(out), c.2)
    }

    // 6. Active transient run block is excluded from `terminal list` while running,
    // and its tracking file is removed once it finishes.
    @fs.mkdir("\{wt_root}/.terminals", recursive=true, allow_existing=true)
    @fs.write_text(
      "\{wt_root}/.terminals/block-worker.json",
      "{\"handle\":\"block:worker\",\"title\":\"web#1\"}",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{dir}/next-title",
      "run-live",
      create_mode=CreateOrTruncate,
    )
    @async.with_task_group(group => {
      let run_task = group.spawn(async fn() {
        run(
          [
            "terminal", "run", "--dir", dir, "--title", "run-live", "--command",
            "gate", "--group", "factorium:web", "--timeout", "10",
          ],
          exe~,
          extra_env=env,
        )
      })
      let polled_flag = "\{dir}/polled.flag"
      let wait_deadline = @async.now() + 5000L
      while !@fs.exists(polled_flag) && @async.now() < wait_deadline {
        @async.sleep(10)
      }
      assert_true(@fs.exists(polled_flag))
      let orphan_marker = "\{wt_root}/.runs/block-orphan"
      @fs.write_text(
        orphan_marker,
        "block:orphan",
        create_mode=CreateOrTruncate,
      )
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

    // 5. Timeout case result.
    let (ct, ot, et) = timeout_task.wait()
    assert_eq((ct, et), (0, ""))
    assert_eq(@json.parse(ot), {
      "exit_code": Json::null(),
      "timed_out": true,
      "output": "out:block:run-timeout\n",
    })
  })

  // All closed blocks match the expected order (run-closed was already gone, so not closed;
  // block:orphan had no pid, so terminal list swept and closed it).
  assert_eq(
    @fs.read_text("\{dir}/closed.log"),
    "block:run-ok\nblock:run-ctrlc\nblock:run-signal\nblock:orphan\nblock:run-live\n",
  )
  assert_eq(@fs.read_text("\{tdir}/closed.log"), "block:run-timeout\n")

  // All transient run markers were cleaned up.
  assert_eq(@fs.readdir("\{wt_root}/.runs").length(), 0)
  assert_eq(@fs.readdir("\{twt_root}/.runs").length(), 0)
}

///|
async test "terminal deliver and send preserve >2KB UTF-8 payloads atomically before Enter" {
  let exe = binary()
  let dir = @scratch.dir("utf8send")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, _, wt_root) = fake_env(dir, with_git=false)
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
  assert_true(out.contains("brew install sunfmin/tap/factorium-rex"))
  assert_true(out.contains("requires `git`, `rex`, and a reachable Rex server"))
  assert_true(out.contains("factorium settings backend"))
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
  @async.with_task_group(outer => {
    let tasks = ["TERM", "INT", "HUP"].map(sig => {
      outer.spawn(async fn() {
        let dir = @scratch.dir("signals-\{sig}")
        defer @async.protect_from_cancel(() => @scratch.remove(dir))
        let (script, wt_root) = fake_run_env(dir)
        let env = {
          "FACTORIUM_REX_BIN": script,
          "FACTORIUM_REX_WORKTREES": wt_root,
        }
        let polled_flag = "\{dir}/polled.flag"
        let close_log = "\{dir}/closed.log"
        @fs.write_text(
          "\{dir}/next-title",
          "run-live",
          create_mode=CreateOrTruncate,
        )
        let mut stdout_text = ""
        @async.with_task_group(group => {
          let proc = @process.spawn(
            group,
            exe,
            [
              "terminal", "run", "--dir", dir, "--title", "run-live", "--command",
              "sleep 60", "--group", "factorium:web", "--timeout", "30",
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
            @async.sleep(10)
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
      })
    })
    for t in tasks {
      t.wait()
    }
  })
}

///|
/// Runs `f` with a stateful fake `rex` backed by one persistent Python process
/// over FIFOs, tracking sessions, windows, tiled split layout rects, block
/// labels, split history, and closed blocks without cold-starting Python per call.
async fn with_stateful_rex(
  dir : String,
  f : async (String, String, String) -> Unit,
) -> Unit {
  let wt_root = "\{dir}/worktrees"
  let state_path = "\{dir}/state.json"
  let req_fifo = "\{dir}/rex-req.fifo"
  let resp_fifo = "\{dir}/rex-resp.fifo"
  let server_py = "\{dir}/rex-server.py"
  let script = "\{dir}/fake-rex.sh"
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let init_state = "{\"next_sid\":1,\"next_wid\":1,\"next_bid\":1,\"sessions\":[],\"splits\":[],\"closed\":[]}"
  @fs.write_text(state_path, init_state, create_mode=CreateOrTruncate)
  let _ = @process.run(
    "mkfifo",
    [req_fifo, resp_fifo],
    stdout=Collect,
    stderr=Collect,
  )
  let py =
    $|import json
    $|
    $|STATE = "\{state_path}"
    $|REQ = "\{req_fifo}"
    $|RESP = "\{resp_fifo}"
    $|
    $|def save(st):
    $|    with open(STATE, "w") as f:
    $|        json.dump(st, f)
    $|
    $|def find_session(st, sid):
    $|    for s in st["sessions"]:
    $|        if s["session_id"] == sid or s["label"] == sid:
    $|            return s
    $|    return None
    $|
    $|def split_node(node, anchor, direction, new_bid):
    $|    if node.get("block_id") == anchor:
    $|        x, y, w, h = node["rect"]
    $|        if direction == "right":
    $|            r1, r2, d = [x, y, w / 2.0, h], [x + w / 2.0, y, w / 2.0, h], "horizontal"
    $|        else:
    $|            r1, r2, d = [x, y, w, h / 2.0], [x, y + h / 2.0, w, h / 2.0], "vertical"
    $|        return True, {
    $|            "rect": [x, y, w, h],
    $|            "split": {
    $|                "direction": d,
    $|                "ratio": 0.5,
    $|                "before": {"rect": r1, "block_id": anchor},
    $|                "after": {"rect": r2, "block_id": new_bid},
    $|            },
    $|        }
    $|    sp = node.get("split")
    $|    if not sp:
    $|        return False, node
    $|    ok, before = split_node(sp["before"], anchor, direction, new_bid)
    $|    if ok:
    $|        sp["before"] = before
    $|        return True, node
    $|    ok, after = split_node(sp["after"], anchor, direction, new_bid)
    $|    if ok:
    $|        sp["after"] = after
    $|        return True, node
    $|    return False, node
    $|
    $|def remove_node(node, bid):
    $|    if node.get("block_id") == bid:
    $|        return None
    $|    sp = node.get("split")
    $|    if not sp:
    $|        return node
    $|    b = remove_node(sp["before"], bid)
    $|    a = remove_node(sp["after"], bid)
    $|    if b is None:
    $|        return a
    $|    if a is None:
    $|        return b
    $|    sp["before"], sp["after"] = b, a
    $|    return node
    $|
    $|def handle(args):
    $|    with open(STATE) as f:
    $|        st = json.load(f)
    $|    if len(args) >= 2 and args[0] == "-S":
    $|        args = args[2:]
    $|    cmd = " ".join(args[:2])
    $|    if cmd == "ls --json":
    $|        out = {"sessions": [{"session_id": s["session_id"], "label": s["label"]} for s in st["sessions"]]}
    $|        return 0, out
    $|    elif cmd == "api call" and len(args) >= 4 and args[2] == "session.create":
    $|        payload = json.loads(args[3])
    $|        sid = f"session:{st['next_sid']}"
    $|        st["next_sid"] += 1
    $|        st["sessions"].append({"session_id": sid, "label": payload["label"], "windows": []})
    $|        save(st)
    $|        return 0, {"session_id": sid}
    $|    elif cmd == "session inspect":
    $|        s = find_session(st, args[2])
    $|        if not s:
    $|            return 1, "Error: session not_found"
    $|        return 0, s
    $|    elif cmd == "window new":
    $|        if "--focus=false" not in args:
    $|            return 1, "missing --focus=false"
    $|        sid = args[args.index("-s") + 1]
    $|        wlabel = args[args.index("-s") + 2]
    $|        cwd = args[args.index("-c") + 1]
    $|        s = find_session(st, sid)
    $|        wid = f"window:{st['next_wid']}"
    $|        st["next_wid"] += 1
    $|        bid = f"block:{st['next_bid']}"
    $|        st["next_bid"] += 1
    $|        s["windows"].append({
    $|            "window_id": wid,
    $|            "label": wlabel,
    $|            "focused_block_id": bid,
    $|            "layers": [{
    $|                "kind": "tiled",
    $|                "layout": {"rect": [0.0, 0.0, 1.0, 1.0], "block_id": bid},
    $|                "blocks": [{"block_id": bid, "label": "shell", "cwd": cwd}],
    $|            }],
    $|        })
    $|        save(st)
    $|        return 0, {"window_id": wid, "block_id": bid}
    $|    elif args and args[0] == "split":
    $|        if "--focus=false" not in args:
    $|            return 1, "missing --focus=false"
    $|        sid = args[args.index("-s") + 1]
    $|        anchor = args[args.index("-b") + 1]
    $|        cwd = args[args.index("-c") + 1]
    $|        direction = [a.split("=", 1)[1] for a in args if a.startswith("--split=")][0]
    $|        label = [a.split("=", 1)[1] for a in args if a.startswith("--label=")][0]
    $|        s = find_session(st, sid)
    $|        bid = f"block:{st['next_bid']}"
    $|        st["next_bid"] += 1
    $|        placed = False
    $|        for w in s["windows"]:
    $|            layer = w["layers"][0]
    $|            ok, layout = split_node(layer["layout"], anchor, direction, bid)
    $|            if ok:
    $|                layer["layout"] = layout
    $|                layer["blocks"].append({"block_id": bid, "label": label, "cwd": cwd})
    $|                st["splits"].append({"window": w["label"], "anchor": anchor, "direction": direction, "block": bid, "label": label})
    $|                placed = True
    $|                break
    $|        if not placed:
    $|            return 1, f"Error: block {anchor} not_found"
    $|        save(st)
    $|        return 0, {"block_id": bid}
    $|    elif cmd == "block rename":
    $|        sid = args[args.index("-s") + 1]
    $|        sep = args.index("--")
    $|        bid, label = args[sep + 1], args[sep + 2]
    $|        s = find_session(st, sid)
    $|        for w in s["windows"]:
    $|            for b in w["layers"][0]["blocks"]:
    $|                if b["block_id"] == bid:
    $|                    b["label"] = label
    $|        save(st)
    $|        return 0, None
    $|    elif cmd == "block close":
    $|        bid = args[4]
    $|        st["closed"].append(bid)
    $|        for s in st["sessions"]:
    $|            kept = []
    $|            for w in s["windows"]:
    $|                layer = w["layers"][0]
    $|                layer["blocks"] = [b for b in layer["blocks"] if b["block_id"] != bid]
    $|                layer["layout"] = remove_node(layer["layout"], bid)
    $|                if layer["blocks"]:
    $|                    if w["focused_block_id"] == bid:
    $|                        w["focused_block_id"] = layer["blocks"][0]["block_id"]
    $|                    kept.append(w)
    $|            s["windows"] = kept
    $|        save(st)
    $|        return 0, None
    $|    elif cmd == "block call":
    $|        bid, method = args[3], args[6]
    $|        found = None
    $|        for s in st["sessions"]:
    $|            for w in s["windows"]:
    $|                for b in w["layers"][0]["blocks"]:
    $|                    if b["block_id"] == bid:
    $|                        found = b
    $|        if not found:
    $|            return 1, "Error: block not_found"
    $|        if method == "process":
    $|            return 0, {"last_exit": None, "child": {"cwd": found["cwd"]}}
    $|        return 0, {"content": ""}
    $|    else:
    $|        return 1, f"unexpected: {args}"
    $|
    $|while True:
    $|    with open(REQ, "rb") as f:
    $|        raw = f.read()
    $|    args = [a.decode("utf-8") for a in raw.split(bytes([0]))[:-1]] if raw else []
    $|    rc, reply = handle(args)
    $|    with open(RESP, "w") as f:
    $|        print(rc, file=f)
    $|        if reply is not None:
    $|            print(json.dumps(reply) if rc == 0 else reply, file=f)
    $|
  @fs.write_text(server_py, py, create_mode=CreateOrTruncate)
  let sh =
    $|#!/bin/sh
    $|if [ "$#" -gt 0 ]; then
    $|  printf '%s\{"\\0"}' "$@" > "\{req_fifo}"
    $|else
    $|  : > "\{req_fifo}"
    $|fi
    $|# The first line is the exit code, followed by JSON on success or an error.
    $|{
    $|  read -r rc || exit 1
    $|  if [ "$rc" != 0 ]; then exec >&2; fi
    $|  while IFS= read -r line; do printf '%s\{"\\n"}' "$line"; done
    $|} < "\{resp_fifo}"
    $|exit "$rc"
    $|
  @fs.write_text(script, sh, create_mode=CreateOrTruncate, permission=0o755)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, async fn() {
      let _ = @process.run(
        "python3",
        [server_py],
        stdin=Empty,
        stdout=Collect,
        stderr=Collect,
        accepted_exit_code=_ => true,
      )
    })
    f(script, wt_root, state_path)
  })
}

///|
async test "one factorium session, window per group, watch window, and alternating largest-block splits" {
  let exe = binary()
  let dir = @scratch.dir("layout")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  with_stateful_rex(dir, async fn(script, wt_root, state_path) {
    let env = {
      "FACTORIUM_REX_BIN": script,
      "FACTORIUM_REX_WORKTREES": wt_root,
    }
    async fn open_term(title : String, group : String?) -> String {
      let args : Array[String] = [
        "terminal", "open", "--dir", dir, "--title", title, "--command", "sh",
      ]
      if group is Some(g) {
        args.push("--group")
        args.push(g)
      }
      let (code, out, err) = run(args, exe~, extra_env=env)
      assert_eq((code, err), (0, ""))
      let ans : @core.Answer = @json.from_json(@json.parse(out))
      guard ans is TerminalOpened(handle~) else {
        fail("expected TerminalOpened, got \{out}")
      }
      handle
    }

    // 1. Two terminals in factorium:a and one in factorium:b -> single session `factorium`,
    // window `a` with 2 blocks (second split from first), window `b` with 1 block.
    let a1 = open_term("a#1", Some("factorium:a"))
    let a2 = open_term("a#2", Some("factorium:a"))
    let b1 = open_term("b#1", Some("factorium:b"))
    assert_eq((a1, a2, b1), ("block:1", "block:2", "block:3"))

    // 2. `--group factorium` and no group both go to window `watch`.
    let w1 = open_term("watch", Some("factorium"))
    let w2 = open_term("owner", None)
    assert_eq((w1, w2), ("block:4", "block:5"))

    // 3. Five terminals in one group -> each split anchored on the largest block,
    // alternating right and below.
    let g1 = open_term("g#1", Some("factorium:grid"))
    let g2 = open_term("g#2", Some("factorium:grid"))
    let g3 = open_term("g#3", Some("factorium:grid"))
    let g4 = open_term("g#4", Some("factorium:grid"))
    let g5 = open_term("g#5", Some("factorium:grid"))
    assert_eq([g1, g2, g3, g4, g5], [
      "block:6", "block:7", "block:8", "block:9", "block:10",
    ])

    let state = @json.parse(@fs.read_text(state_path))
    guard state is Object(sm) &&
      sm.get("sessions") is Some(Array(sessions)) &&
      sm.get("splits") is Some(Array(splits)) else {
      fail("bad state: \{state.stringify()}")
    }
    // Only one session, labelled `factorium`.
    assert_eq(sessions.length(), 1)
    guard sessions[0] is Object(s0) &&
      s0.get("label") is Some(String("factorium")) &&
      s0.get("windows") is Some(Array(windows)) else {
      fail("expected single factorium session")
    }
    assert_eq(windows.length(), 4)
    fn win_summary(w : Json) -> (String, Array[(String, String)]) {
      guard w is Object(wm) &&
        wm.get("label") is Some(String(lbl)) &&
        wm.get("layers") is Some(Array([Object(layer), ..])) &&
        layer.get("blocks") is Some(Array(blocks)) else {
        return ("", [])
      }
      let out : Array[(String, String)] = []
      for b in blocks {
        if b is Object(bm) &&
          bm.get("block_id") is Some(String(id)) &&
          bm.get("label") is Some(String(bl)) {
          out.push((id, bl))
        }
      }
      (lbl, out)
    }

    assert_eq(
      win_summary(windows[0]),
      ("a", [("block:1", "a#1"), ("block:2", "a#2")]),
    )
    assert_eq(win_summary(windows[1]), ("b", [("block:3", "b#1")]))
    assert_eq(
      win_summary(windows[2]),
      ("watch", [("block:4", "watch"), ("block:5", "owner")]),
    )
    assert_eq(
      win_summary(windows[3]),
      (
        "grid",
        [
          ("block:6", "g#1"),
          ("block:7", "g#2"),
          ("block:8", "g#3"),
          ("block:9", "g#4"),
          ("block:10", "g#5"),
        ],
      ),
    )

    // Verify the four splits in `grid`: largest block each time, alternating right/below.
    let grid_splits : Array[(String, String)] = []
    for sp in splits {
      if sp is Object(spm) &&
        spm.get("window") is Some(String("grid")) &&
        spm.get("anchor") is Some(String(anchor)) &&
        spm.get("direction") is Some(String(direction)) {
        grid_splits.push((anchor, direction))
      }
    }
    assert_eq(grid_splits, [
      ("block:6", "right"),
      ("block:6", "below"),
      ("block:7", "right"),
      ("block:6", "below"),
    ])
  })
}

///|
async test "terminal list ignores user blocks, drops dead records, and sweeps stale runs without killing sessions" {
  let exe = binary()
  let dir = @scratch.dir("own")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  with_stateful_rex(dir, async fn(script, wt_root, state_path) {
    let env = {
      "FACTORIUM_REX_BIN": script,
      "FACTORIUM_REX_WORKTREES": wt_root,
    }
    let wt_a = "\{dir}/wt-a"
    @fs.mkdir(wt_a, recursive=true, allow_existing=true)

    // Open one factorium-owned terminal.
    let (co, oo, eo) = run(
      [
        "terminal", "open", "--dir", wt_a, "--title", "worker#1", "--command", "sh",
        "--group", "factorium:a",
      ],
      exe~,
      extra_env=env,
    )
    assert_eq((co, eo), (0, ""))
    assert_eq(@json.parse(oo), { "handle": "block:1" })

    // Inject a user-opened block directly into session `factorium` (with cwd inside wt_a),
    // plus a stale `.terminals/` record whose block Rex does not have,
    // plus a dead-pid `.runs/` marker.
    let state_raw = @fs.read_text(state_path)
    let injected = state_raw.replace(
      old="\"blocks\": [{\"block_id\": \"block:1\", \"label\": \"worker#1\", \"cwd\": \"\{wt_a}\"}]",
      new="\"blocks\": [{\"block_id\": \"block:1\", \"label\": \"worker#1\", \"cwd\": \"\{wt_a}\"}, {\"block_id\": \"block:user\", \"label\": \"user-shell\", \"cwd\": \"\{wt_a}\"}]",
    )
    assert_true(injected != state_raw)
    @fs.write_text(state_path, injected, create_mode=CreateOrTruncate)
    let dead_record = "\{wt_root}/.terminals/block-gone.json"
    @fs.write_text(
      dead_record,
      "{\"handle\":\"block:gone\",\"title\":\"gone\"}",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{wt_root}/.runs", recursive=true, allow_existing=true)
    let stale_run = "\{wt_root}/.runs/block-stale-run"
    @fs.write_text(stale_run, "block:stale-run", create_mode=CreateOrTruncate)

    // `terminal list` returns only block:1, drops dead_record, sweeps stale_run,
    // and ignores block:user.
    let (cl, ol, el) = run(["terminal", "list"], exe~, extra_env=env)
    assert_eq((cl, el), (0, ""))
    assert_eq(@json.parse(ol), {
      "terminals": [{ "handle": "block:1", "title": "worker#1" }],
    })
    assert_false(@fs.exists(dead_record))
    assert_false(@fs.exists(stale_run))

    // `worktree clear` closes only block:1 and never touches block:user or deletes the session.
    let (cc, oc, ec) = run(
      ["worktree", "clear", "--path", wt_a],
      exe~,
      extra_env=env,
    )
    assert_eq((cc, ec), (0, ""))
    assert_eq(@json.parse(oc), { "ok": true })
    let after = @json.parse(@fs.read_text(state_path))
    guard after is Object(am) &&
      am.get("closed") is Some(Array(closed)) &&
      am.get("sessions") is Some(Array(sessions)) else {
      fail("bad state: \{after.stringify()}")
    }
    assert_eq(closed, [Json::string("block:stale-run"), Json::string("block:1")])
    assert_eq(sessions.length(), 1)
    let remaining_ids = @core.session_block_ids(sessions[0])
    assert_eq(remaining_ids.length(), 1)
    assert_true(remaining_ids.contains("block:user"))
    assert_false(@fs.exists("\{wt_root}/.terminals/block-1.json"))
  })
}

///|
async test "open_block retry, run error cleanup, and failed-close marker retention" {
  let exe = binary()
  let dir = @scratch.dir("open-block")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let wt_root = "\{dir}/worktrees"
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let retry_flag = "\{dir}/retry-once.flag"
  let close_log = "\{dir}/closed.log"
  let script = "\{dir}/fake-rex-mutants.sh"
  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "ls --json")
    $|    if [ -f "\{retry_flag}" ]; then
    $|      echo '{"sessions":[]}'
    $|    else
    $|      echo '{"sessions":[{"session_id":"session:stale-retry","label":"factorium"}]}'
    $|    fi
    $|    ;;
    $|  "api call")
    $|    echo '{"session_id":"session:fresh-retry"}'
    $|    ;;
    $|  "session inspect")
    $|    printf '{"session_id":"%s","label":"factorium","windows":[]}\{"\\n"}' "$3"
    $|    ;;
    $|  "window new")
    $|    sid="$4"
    $|    wlabel="$5"
    $|    if [ "$sid" = "session:stale-retry" ]; then
    $|      touch "\{retry_flag}"
    $|      echo "Error: session not_found" >&2
    $|      exit 1
    $|    fi
    $|    printf '{"window_id":"w:%s","block_id":"block:%s"}\{"\\n"}' "$wlabel" "$wlabel"
    $|    ;;
    $|  "block rename")
    $|    exit 0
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
    $|          block:close-fail)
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

  // 1. `open_block` retries once when `window new` fails with not_found for a stale session.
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
      "--group", "factorium:proc-err",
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
      "--group", "factorium:close-fail",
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
}

///|
fn assert_backend_refused(
  code : Int32,
  out : String,
  err : String,
) -> String raise {
  assert_eq((code, err), (1, ""))
  let refused : @core.Answer = @json.from_json(@json.parse(out))
  guard refused is Refused(faults~, ..) && faults.length() == 1 else {
    fail("expected Refused, got \{out}")
  }
  assert_eq(faults[0].code, Backend)
  faults[0].message
}

///|
async test "doctor reports findings when git, rex, or Rex server fails" {
  let exe = binary()
  let dir = @scratch.dir("doctor-err")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let fail_bin = "\{dir}/fail.sh"
  @fs.write_text(
    fail_bin,
    "#!/bin/sh\nexit 7\n",
    create_mode=CreateOrTruncate,
    permission=0o755,
  )
  let unreachable_rex = "\{dir}/unreachable-rex.sh"
  @fs.write_text(
    unreachable_rex,
    "#!/bin/sh\nif [ \"$1\" = \"-S\" ]; then shift 2; fi\nif [ \"$1\" = \"version\" ]; then echo \"rex 1.0\"; exit 0; fi\necho \"server down\" >&2\nexit 1\n",
    create_mode=CreateOrTruncate,
    permission=0o755,
  )

  // 1. Missing binaries for both git and rex.
  let (c1, o1, e1) = run(["doctor"], exe~, extra_env={
    "FACTORIUM_GIT_BIN": "\{dir}/no-git",
    "FACTORIUM_REX_BIN": "\{dir}/no-rex",
  })
  assert_eq((c1, e1), (0, ""))
  let a1 : @core.Answer = @json.from_json(@json.parse(o1))
  guard a1 is Doctor(findings=f1) && f1.length() == 2 else {
    fail("expected 2 findings, got \{o1}")
  }
  assert_true(f1[0].finding.contains("no-git"))
  assert_true(f1[1].finding.contains("no-rex"))

  // 2. Non-zero exit codes from `git --version` and `rex version`.
  let (c2, o2, e2) = run(["doctor"], exe~, extra_env={
    "FACTORIUM_GIT_BIN": fail_bin,
    "FACTORIUM_REX_BIN": fail_bin,
  })
  assert_eq((c2, e2), (0, ""))
  let a2 : @core.Answer = @json.from_json(@json.parse(o2))
  guard a2 is Doctor(findings=f2) && f2.length() == 2 else {
    fail("expected 2 findings, got \{o2}")
  }
  assert_true(f2[0].finding.contains("exited 7"))
  assert_true(f2[1].finding.contains("exited 7"))

  // 3. `rex version` succeeds but `rex whoami --json` fails.
  let (c3, o3, e3) = run(["doctor"], exe~, extra_env={
    "FACTORIUM_REX_BIN": unreachable_rex,
  })
  assert_eq((c3, e3), (0, ""))
  let a3 : @core.Answer = @json.from_json(@json.parse(o3))
  guard a3 is Doctor(findings=f3) && f3.length() == 1 else {
    fail("expected 1 finding, got \{o3}")
  }
  assert_true(f3[0].finding.contains("Rex server is unreachable"))
  assert_true(f3[0].finding.contains("server down"))
}

///|
async test "worktree clear propagates Rex failures, list drops unreadable meta alone, remove falls back" {
  let exe = binary()
  let dir = @scratch.dir("wt-err")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }

  // Create two real worktrees.
  let (c1, o1, e1) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "keep", "--branch", "wt-keep",
      "--rev", "HEAD", "--comment", "alive",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c1, e1), (0, ""))
  let a1 : @core.Answer = @json.from_json(@json.parse(o1))
  guard a1 is WorktreeCreated(path=wt_keep) else {
    fail("expected WorktreeCreated, got \{o1}")
  }
  let (c2, o2, e2) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "gone", "--branch", "wt-gone",
      "--rev", "HEAD", "--comment", "stale",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c2, e2), (0, ""))
  let a2 : @core.Answer = @json.from_json(@json.parse(o2))
  guard a2 is WorktreeCreated(path=wt_gone) else {
    fail("expected WorktreeCreated, got \{o2}")
  }

  // 1. Delete `wt_gone` on disk and inject malformed/unparseable/unstatable meta files;
  // `worktree list` returns only `wt_keep` and drops the unreadable meta files, keeping
  // those of missing worktrees for `worktree remove`.
  @fs.remove(wt_gone, recursive=true, allow_missing=true)
  let not_a_dir = "\{dir}/not-a-dir"
  @fs.write_text(not_a_dir, "file", create_mode=CreateOrTruncate)
  let malformed_meta = "\{wt_root}/.meta/malformed.json"
  let corrupt_meta = "\{wt_root}/.meta/corrupt.json"
  let enotdir_meta = "\{wt_root}/.meta/enotdir.json"
  @fs.write_text(
    malformed_meta,
    "{\"foo\":\"bar\"}",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(corrupt_meta, "{not json", create_mode=CreateOrTruncate)
  @fs.write_text(
    enotdir_meta,
    "{\"path\":\"\{not_a_dir}/child\",\"repo\":\"\{repo}\",\"name\":\"bad\",\"comment\":\"enotdir\"}",
    create_mode=CreateOrTruncate,
  )
  let (cl, ol, el) = run(["worktree", "list"], exe~, extra_env=env)
  assert_eq((cl, el), (0, ""))
  assert_eq(@json.parse(ol), {
    "worktrees": [
      { "path": ToJson::to_json(wt_keep), "name": "keep", "comment": "alive" },
    ],
  })
  assert_false(@fs.exists(malformed_meta))
  assert_false(@fs.exists(corrupt_meta))
  assert_true(@fs.exists(enotdir_meta))
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 3)

  // 2. `worktree clear` propagates Rex unreachable and `block close` failures as exit 1 backend refusals,
  // preserving the first `block close` error when multiple closes fail.
  @fs.mkdir("\{wt_root}/.terminals", recursive=true, allow_existing=true)
  let term_rec = "\{wt_root}/.terminals/block-1.json"
  let term_rec2 = "\{wt_root}/.terminals/block-2.json"
  @fs.write_text(
    term_rec,
    "{\"handle\":\"block:1\",\"title\":\"t1\"}",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    term_rec2,
    "{\"handle\":\"block:2\",\"title\":\"t2\"}",
    create_mode=CreateOrTruncate,
  )
  let (cu, ou, eu) = run(["worktree", "clear", "--path", wt_keep], exe~, extra_env={
    "FACTORIUM_REX_BIN": "\{dir}/no-rex",
    "FACTORIUM_REX_WORKTREES": wt_root,
  })
  let _ = assert_backend_refused(cu, ou, eu)
  assert_true(@fs.exists(term_rec))
  assert_true(@fs.exists(term_rec2))

  let close_fail_rex = "\{dir}/close-fail-rex.sh"
  let close_fail_body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "ls --json")
    $|    echo '{"sessions":[{"session_id":"session:1","label":"factorium"}]}'
    $|    ;;
    $|  "session inspect")
    $|    echo '{"session_id":"session:1","label":"factorium","windows":[{"window_id":"w:1","label":"web","layers":[{"kind":"tiled","blocks":[{"block_id":"block:1"},{"block_id":"block:2"}]}]}]}'
    $|    ;;
    $|  "block call")
    $|    echo '{"last_exit":null,"child":{"cwd":"\{wt_keep}"}}'
    $|    ;;
    $|  "block close")
    $|    if [ "$4" = "block:1" ]; then
    $|      echo "Error: permission denied first" >&2
    $|    else
    $|      echo "Error: permission denied second" >&2
    $|    fi
    $|    exit 1
    $|    ;;
    $|  *)
    $|    echo "unexpected: $*" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|
  @fs.write_text(
    close_fail_rex,
    close_fail_body,
    create_mode=CreateOrTruncate,
    permission=0o755,
  )
  let (cf, of, ef) = run(["worktree", "clear", "--path", wt_keep], exe~, extra_env={
    "FACTORIUM_REX_BIN": close_fail_rex,
    "FACTORIUM_REX_WORKTREES": wt_root,
  })
  let msg = assert_backend_refused(cf, of, ef)
  assert_true(msg.contains("permission denied first"))
  assert_true(@fs.exists(term_rec))
  assert_true(@fs.exists(term_rec2))

  // 3. `worktree remove` keeps terminal cleanup best-effort (even when Rex is unreachable)
  // and falls back to recursive removal when `git worktree remove` fails.
  let fake_git = "\{dir}/fake-git.sh"
  let fake_git_body =
    $|#!/bin/sh
    $|case " $* " in
    $|  *" worktree remove "*)
    $|    echo "simulated git worktree remove failure" >&2
    $|    exit 1
    $|    ;;
    $|esac
    $|exec git "$@"
    $|
  @fs.write_text(
    fake_git,
    fake_git_body,
    create_mode=CreateOrTruncate,
    permission=0o755,
  )
  let (cr, or_, er) = run(["worktree", "remove", "--path", wt_keep], exe~, extra_env={
    "FACTORIUM_GIT_BIN": fake_git,
    "FACTORIUM_REX_BIN": "\{dir}/no-rex",
    "FACTORIUM_REX_WORKTREES": wt_root,
  })
  assert_eq((cr, er), (0, ""))
  assert_eq(@json.parse(or_), { "ok": true })
  assert_false(@fs.exists(wt_keep))
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 2)
}

///|
async test "terminal ready screen-stability/exit/timeout and deliver interrupt+queued fallback" {
  let exe = binary()
  let dir = @scratch.dir("ready-deliver")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let wt_root = "\{dir}/worktrees"
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let tick_file = "\{dir}/tick"
  let events_log = "\{dir}/events.log"
  let script = "\{dir}/fake-rex-rd.sh"
  let body =
    $|#!/bin/sh
    $|if [ "$1" = "-S" ]; then shift 2; fi
    $|case "$1 $2" in
    $|  "block call")
    $|    handle="$4"
    $|    method="$7"
    $|    case "$method" in
    $|      process)
    $|        if [ "$handle" = "block:exited" ]; then
    $|          echo '{"last_exit":{"exit_code":0}}'
    $|        else
    $|          echo '{"last_exit":null,"child":{"pid":1,"name":"claude","cwd":"/tmp"}}'
    $|        fi
    $|        ;;
    $|      program_status)
    $|        case "$handle" in
    $|          block:stable) echo '{"records":[]}' ;;
    $|          block:timeout) echo '{"records":[{"state":"working"}]}' ;;
    $|          block:queued) echo '{"records":[{"state":"idle"}]}' ;;
    $|          *) echo '{"records":[]}' ;;
    $|        esac
    $|        ;;
    $|      format)
    $|        if [ "$handle" = "block:timeout" ]; then
    $|          n=$(cat "\{tick_file}" 2>/dev/null || echo 0)
    $|          n=$((n + 1))
    $|          echo "$n" > "\{tick_file}"
    $|          printf '{"content":"tick-%s"}\{"\\n"}' "$n"
    $|        else
    $|          echo '{"content":"prompt> "}'
    $|        fi
    $|        ;;
    $|      modes)
    $|        echo '{"modes":[{"name":"bracketed_paste","number":2004,"set":false}]}'
    $|        ;;
    $|      *)
    $|        echo "unexpected method: $method" >&2
    $|        exit 1
    $|        ;;
    $|    esac
    $|    ;;
    $|  "send "*)
    $|    if [ "$#" -eq 5 ]; then
    $|      payload=$(cat)
    $|      echo "STDIN:$payload" >> "\{events_log}"
    $|    else
    $|      echo "RAW:$6" >> "\{events_log}"
    $|    fi
    $|    exit 0
    $|    ;;
    $|  "send-key "*)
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
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }

  // Run the sleeping cases concurrently so the whole test finishes in ~1.1s.
  @async.with_task_group(group => {
    let t_stable = group.spawn(async fn() {
      run(
        ["terminal", "ready", "--handle", "block:stable", "--timeout", "5"],
        exe~,
        extra_env=env,
      )
    })
    let t_exited = group.spawn(async fn() {
      run(
        ["terminal", "ready", "--handle", "block:exited", "--timeout", "5"],
        exe~,
        extra_env=env,
      )
    })
    let t_timeout = group.spawn(async fn() {
      run(
        ["terminal", "ready", "--handle", "block:timeout", "--timeout", "1"],
        exe~,
        extra_env=env,
      )
    })
    let t_queued = group.spawn(async fn() {
      run(
        [
          "terminal", "deliver", "--handle", "block:queued", "--interrupt", "C-c",
          "--text", "hello",
        ],
        exe~,
        extra_env=env,
      )
    })

    let (cs, os, es) = t_stable.wait()
    assert_eq((cs, es), (0, ""))
    assert_eq(@json.parse(os), { "ok": true })

    let (ce, oe, ee) = t_exited.wait()
    let emsg = assert_backend_refused(ce, oe, ee)
    assert_true(emsg.contains("exited while waiting"))

    let (ct, ot, et) = t_timeout.wait()
    let tmsg = assert_backend_refused(ct, ot, et)
    assert_true(tmsg.contains("timed out"))

    let (cq, oq, eq) = t_queued.wait()
    assert_eq((cq, eq), (0, ""))
    assert_eq(@json.parse(oq), { "delivery": "queued" })
  })

  assert_eq(@fs.read_text(events_log), "RAW:C-c\nSTDIN:hello\nKEY:enter\n")
}

///|
/// Runs `f` with a persistent fake `rex` serving >1 MiB scrollback buffers over
/// FIFOs, mirroring Rex's `format(max_bytes)` + `blob_read(id, offset, max_bytes)`
/// and returning `413 too_large` when `format` omits `max_bytes`.
async fn with_big_rex(
  dir : String,
  f : async (String, String, String, String, String) -> Unit,
) -> Unit {
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let req_fifo = "\{dir}/rex-req.fifo"
  let resp_fifo = "\{dir}/rex-resp.fifo"
  let server_py = "\{dir}/big-rex-server.py"
  let script = "\{dir}/fake-rex-big.sh"
  let close_log = "\{dir}/closed.log"
  let proc_log = "\{dir}/proc.log"
  let rpc_log = "\{dir}/rpc.log"
  let tick_file = "\{dir}/tick.txt"
  let _ = @process.run(
    "mkfifo",
    [req_fifo, resp_fifo],
    stdout=Collect,
    stderr=Collect,
  )
  let py =
    $|import json, os
    $|
    $|REQ = "\{req_fifo}"
    $|RESP = "\{resp_fifo}"
    $|CLOSE_LOG = "\{close_log}"
    $|PROC_LOG = "\{proc_log}"
    $|RPC_LOG = "\{rpc_log}"
    $|TICK_FILE = "\{tick_file}"
    $|NL = chr(10)
    $|
    $|# Precompute >1 MiB UTF-8 scrollback buffers once so each RPC is ~1 ms.
    $|DEFAULT_RAW = (
    $|    "HEAD-0001" + NL + "HEAD-0002" + NL
    $|    + ("MID-LINE-00000-" + ("─" * 30) + NL) * 11500
    $|    + NL.join(["TAIL-0001", "TAIL-0002", "TAIL-0003", "TAIL-0004", "TAIL-0005"]) + NL
    $|).encode("utf-8")
    $|WIDE_RAW = (
    $|    NL.join(f"WIDE-{i:04d}-" + ("─" * 1490) for i in range(1, 301)) + NL
    $|).encode("utf-8")
    $|# Its last 128 KiB start at an ASCII line; every later chunk starts at a real U+FFFD.
    $|FFFD_RAW = (
    $|    ("H" * 100 + NL) * 11000 + "x" * 2028 + NL + (chr(0xFFFD) * 1000 + NL) * 43
    $|).encode("utf-8")
    $|CHANGING_HEAD = "HEAD-LINE-0001" + NL + ("H" * 100 + NL) * 11000
    $|ticks = 0
    $|
    $|def scrollback_for(handle, advance=False):
    $|    global ticks
    $|    if handle == "block:wide-lines":
    $|        return WIDE_RAW
    $|    if handle == "block:fffd-lines":
    $|        return FFFD_RAW
    $|    if handle == "block:ready-changing":
    $|        if advance:
    $|            ticks += 1
    $|            with open(TICK_FILE, "w") as f:
    $|                f.write(str(ticks))
    $|        tail_tag = "TICK-1" if ticks <= 1 else "STABLE-PROMPT>"
    $|        return (CHANGING_HEAD + f"TAIL-LINE-A{NL}{tail_tag}{NL}").encode("utf-8")
    $|    return DEFAULT_RAW
    $|
    $|def align_end(raw, offset, end):
    $|    if end >= len(raw):
    $|        return len(raw)
    $|    while end > offset and (raw[end] & 0xC0) == 0x80:
    $|        end -= 1
    $|    return end
    $|
    $|def slice_utf8_json_bounded(raw, offset, max_bytes):
    $|    limit = min(max_bytes, 983040)
    $|    end = align_end(raw, offset, min(len(raw), offset + limit))
    $|    while True:
    $|        text = raw[offset:end].decode("utf-8", errors="replace")
    $|        jlen = len(json.dumps(text, ensure_ascii=False).encode("utf-8")) - 2
    $|        if jlen <= limit or end <= offset:
    $|            return text, end >= len(raw)
    $|        end = align_end(raw, offset, max(offset, end - max(1, jlen - limit)))
    $|
    $|def handle(args):
    $|    if len(args) >= 2 and args[0] == "-S":
    $|        args = args[2:]
    $|    cmd = " ".join(args[:2])
    $|    if cmd == "ls --json":
    $|        return 0, {"sessions": [{"session_id": "session:1", "label": "factorium"}]}
    $|    if cmd == "session inspect":
    $|        return 0, {"session_id": "session:1", "label": "factorium", "windows": []}
    $|    if cmd == "window new":
    $|        wlabel = args[4]
    $|        return 0, {"window_id": f"w:{wlabel}", "block_id": f"block:{wlabel}"}
    $|    if cmd == "block rename":
    $|        return 0, None
    $|    if cmd == "block close":
    $|        with open(CLOSE_LOG, "a") as f:
    $|            f.write(args[3] + NL)
    $|        return 0, None
    $|    if cmd == "block call":
    $|        h, method, payload = args[3], args[6], json.loads(args[7])
    $|        if method == "process":
    $|            with open(PROC_LOG, "a") as f:
    $|                f.write(h + NL)
    $|            if h in ("block:big-run", "block:nomark"):
    $|                return 0, {"last_exit": {"exit_code": 0}}
    $|            return 0, {"last_exit": None, "child": {"pid": 1, "name": "claude", "cwd": "/tmp"}}
    $|        if method == "program_status":
    $|            return 0, {"records": []}
    $|        if method == "format":
    $|            with open(RPC_LOG, "a") as f:
    $|                f.write(f"format:{h}:{json.dumps(payload, sort_keys=True)}{NL}")
    $|            raw = scrollback_for(h, advance=True)
    $|            max_bytes = payload.get("max_bytes", 0)
    $|            if not max_bytes:
    $|                if len(raw) > 1048576:
    $|                    return 1, "Error: stream response failed: control response exceeds 1048576 bytes (status=413 code=too_large)"
    $|                return 0, {"content": raw.decode("utf-8")}
    $|            text, eof = slice_utf8_json_bounded(raw, 0, max_bytes)
    $|            if eof:
    $|                return 0, {"content": text, "total": len(raw), "eof": True}
    $|            return 0, {"content": text, "id": 42, "total": len(raw)}
    $|        if method == "blob_read":
    $|            with open(RPC_LOG, "a") as f:
    $|                f.write(f"blob_read:{h}:{json.dumps(payload, sort_keys=True)}{NL}")
    $|            if payload.get("id") != 42:
    $|                return 1, "Error: blob not_found"
    $|            raw = scrollback_for(h)
    $|            offset = payload.get("offset", 0)
    $|            if offset < 0:
    $|                return 1, "Error: invalid offset"
    $|            max_bytes = payload.get("max_bytes", 49152) or 49152
    $|            cap = {"block:wide-lines": 100000, "block:fffd-lines": 50000}.get(h, max_bytes)
    $|            text, eof = slice_utf8_json_bounded(raw, offset, cap)
    $|            return 0, {"id": 42, "data": text, "total": len(raw), "eof": eof}
    $|        return 1, f"unexpected method: {method}"
    $|    return 1, f"unexpected: {args}"
    $|
    $|while True:
    $|    with open(REQ, "rb") as f:
    $|        raw = f.read()
    $|    args = [a.decode("utf-8") for a in raw.split(bytes([0]))[:-1]] if raw else []
    $|    rc, reply = handle(args)
    $|    with open(RESP, "w") as f:
    $|        print(rc, file=f)
    $|        if reply is not None:
    $|            print(json.dumps(reply, ensure_ascii=False) if rc == 0 else reply, file=f)
    $|
  @fs.write_text(server_py, py, create_mode=CreateOrTruncate)
  let sh =
    $|#!/bin/sh
    $|if [ "$#" -gt 0 ]; then
    $|  printf '%s\{"\\0"}' "$@" > "\{req_fifo}"
    $|else
    $|  : > "\{req_fifo}"
    $|fi
    $|{
    $|  read -r rc || exit 1
    $|  if [ "$rc" != 0 ]; then exec >&2; fi
    $|  cat
    $|} < "\{resp_fifo}"
    $|exit "$rc"
    $|
  @fs.write_text(script, sh, create_mode=CreateOrTruncate, permission=0o755)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, async fn() {
      let _ = @process.run(
        "python3",
        [server_py],
        stdin=Empty,
        stdout=Collect,
        stderr=Collect,
        accepted_exit_code=_ => true,
      )
    })
    f(script, close_log, proc_log, rpc_log, tick_file)
  })
}

///|
async test "terminal screen, ready, and run handle >1 MiB scrollback via format max_bytes + blob_read and return tail" {
  let exe = binary()
  let dir = @scratch.dir("big-scrollback")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  @async.with_task_group(outer => {
    let t_fast = outer.spawn(async fn() {
      let d = "\{dir}/fast"
      let wt_root = "\{d}/worktrees"
      let wt_root_bad = "\{d}/worktrees-bad"
      @fs.mkdir(wt_root, recursive=true, allow_existing=true)
      @fs.mkdir(wt_root_bad, recursive=true, allow_existing=true)
      with_big_rex(d, async fn(script, close_log, proc_log, rpc_log, _) {
        let env = {
          "FACTORIUM_REX_BIN": script,
          "FACTORIUM_REX_WORKTREES": wt_root,
        }

        // 1. `terminal screen --lines 5` on >1 MiB scrollback seeks to tail and returns last 5 lines, NOT head.
        let (cs, os, es) = run(
          ["terminal", "screen", "--handle", "block:big-screen", "--lines", "5"],
          exe~,
          extra_env=env,
        )
        assert_eq((cs, es), (0, ""))
        assert_eq(@json.parse(os), {
          "status": "running",
          "lines": [
            "TAIL-0001", "TAIL-0002", "TAIL-0003", "TAIL-0004", "TAIL-0005",
          ],
        })
        let rpc1 = @fs.read_text(rpc_log)
        assert_true(rpc1.contains("\"max_bytes\": 983040"), msg=rpc1)
        assert_true(rpc1.contains("blob_read:block:big-screen:"), msg=rpc1)
        assert_false(rpc1.contains("\"offset\": 0"), msg=rpc1)

        // 2. `terminal screen --lines 40` on wide lines (>4.5 KiB/line, >1.3 MiB total)
        // expands the tail window, spans multi-chunk `blob_read`, and returns 40 intact tail lines.
        let (cw, ow, ew) = run(
          [
            "terminal", "screen", "--handle", "block:wide-lines", "--lines", "40",
          ],
          exe~,
          extra_env=env,
        )
        assert_eq((cw, ew), (0, ""))
        let aw : @core.Answer = @json.from_json(@json.parse(ow))
        guard aw is ScreenRunning(lines=wide_lines) else {
          fail("expected ScreenRunning, got \{ow}")
        }
        assert_eq(wide_lines.length(), 40)
        assert_true(wide_lines[0].has_prefix("WIDE-0261-"), msg=wide_lines[0])
        assert_true(wide_lines[39].has_prefix("WIDE-0300-"), msg=wide_lines[39])
        assert_false(wide_lines[0].contains("\u{FFFD}"), msg=wide_lines[0])

        // More lines than the scrollback holds: no tail window has them, so all of it comes back.
        let (ca, oa, ea) = run(
          [
            "terminal", "screen", "--handle", "block:wide-lines", "--lines", "400",
          ],
          exe~,
          extra_env=env,
        )
        assert_eq((ca, ea), (0, ""))
        let aa : @core.Answer = @json.from_json(@json.parse(oa))
        guard aa is ScreenRunning(lines=all_lines) else {
          fail("expected ScreenRunning, got \{oa}")
        }
        assert_eq(all_lines.length(), 300)
        assert_true(all_lines[0].has_prefix("WIDE-0001-"), msg=all_lines[0])

        // U+FFFD the terminal itself printed, at the start of a later chunk, counts whole:
        // no text is read twice.
        let (cf, of_, ef) = run(
          [
            "terminal", "screen", "--handle", "block:fffd-lines", "--lines", "40",
          ],
          exe~,
          extra_env=env,
        )
        assert_eq((cf, ef), (0, ""))
        let af : @core.Answer = @json.from_json(@json.parse(of_))
        guard af is ScreenRunning(lines=fffd_lines) else {
          fail("expected ScreenRunning, got \{of_}")
        }
        assert_eq(fffd_lines.map(l => l.length()), FixedArray::make(40, 1000))

        // 3. `terminal run` on >1 MiB output concatenates `format` + `blob_read` through EOF,
        // returning full output including both head and tail (not only the leading 960 KiB head).
        let (c1, o1, e1) = run(
          [
            "terminal", "run", "--dir", d, "--title", "big-run", "--command", "true",
            "--group", "factorium:big-run",
          ],
          exe~,
          extra_env=env,
        )
        assert_eq((c1, e1), (0, ""))
        let run_ans : @core.Answer = @json.from_json(@json.parse(o1))
        guard run_ans
          is TerminalRan(exit_code=Some(0), timed_out=false, output~) else {
          fail("expected TerminalRan, got \{o1}")
        }
        assert_true(output.has_prefix("HEAD-0001\nHEAD-0002\n"))
        assert_true(
          output.has_suffix(
            "TAIL-0001\nTAIL-0002\nTAIL-0003\nTAIL-0004\nTAIL-0005\n",
          ),
        )
        assert_true(@core.utf8_byte_len(output) > 1048576L)
        assert_eq(@fs.read_text(close_log), "block:big-run\n")

        // 4. When `.runs` cannot be written (regular file), `terminal run` closes the block
        // and returns a `backend` refusal without entering the polling loop.
        @fs.remove(close_log, allow_missing=true)
        @fs.remove(proc_log, allow_missing=true)
        @fs.write_text(
          "\{wt_root_bad}/.runs",
          "not-a-dir",
          create_mode=CreateOrTruncate,
        )
        let (c2, o2, e2) = run(
          [
            "terminal", "run", "--dir", d, "--title", "nomark", "--command", "true",
            "--group", "factorium:nomark",
          ],
          exe~,
          extra_env={
            "FACTORIUM_REX_BIN": script,
            "FACTORIUM_REX_WORKTREES": wt_root_bad,
          },
        )
        let _ = assert_backend_refused(c2, o2, e2)
        assert_eq(@fs.read_text(close_log), "block:nomark\n")
        assert_false(@fs.exists(proc_log))
      })
    })

    // 5. `terminal ready` succeeds on >1 MiB scrollback (stable and changing-tail-then-stable).
    let t_stable = outer.spawn(async fn() {
      let d = "\{dir}/stable"
      with_big_rex(d, async fn(script, _, _, _, _) {
        let (cr, or_, er) = run(
          [
            "terminal", "ready", "--handle", "block:big-screen", "--timeout", "5",
          ],
          exe~,
          extra_env={
            "FACTORIUM_REX_BIN": script,
            "FACTORIUM_REX_WORKTREES": "\{d}/worktrees",
          },
        )
        assert_eq((cr, er), (0, ""))
        assert_eq(@json.parse(or_), { "ok": true })
      })
    })
    let t_changing = outer.spawn(async fn() {
      let d = "\{dir}/changing"
      with_big_rex(d, async fn(script, _, _, _, tick_file) {
        let (cr, or_, er) = run(
          [
            "terminal", "ready", "--handle", "block:ready-changing", "--timeout",
            "5",
          ],
          exe~,
          extra_env={
            "FACTORIUM_REX_BIN": script,
            "FACTORIUM_REX_WORKTREES": "\{d}/worktrees",
          },
        )
        assert_eq((cr, er), (0, ""))
        assert_eq(@json.parse(or_), { "ok": true })
        // Must have polled 3 times (tick 1 != tick 2, tick 2 == tick 3),
        // proving it inspected the changing tail rather than the unchanging head.
        assert_eq(@fs.read_text(tick_file).trim(), "3")
      })
    })

    t_fast.wait()
    t_stable.wait()
    t_changing.wait()
  })
}

///|
async test "terminal --help documents one session, window per group, and split per terminal" {
  let (code, out, err) = run(["terminal", "--help"])
  assert_eq((code, err), (0, ""))
  assert_true(out.contains("session `factorium`"))
  assert_true(out.contains("window for `--group` (default `watch`)"))
  assert_true(out.contains("closes the block when it finishes or is ended"))
  assert_true(out.contains("`factorium:<name>` uses window `<name>`"))
  assert_true(out.contains("Readiness, input delivery, and OSC 7501"))
  assert_true(out.contains("`program_status`"))
  assert_true(out.contains("`idle`, `done`, `blocked`, or `error`"))
  assert_true(out.contains("`bracketed_paste`"))
  assert_true(out.contains("500 bytes"))
  assert_true(out.contains("80 ms"))
  assert_true(out.contains("What outlives a closed block"))
  assert_true(out.contains("`$$` is the block's session id"))
}

///|
test "the manual is whole" {
  @help.check(manual())
}

///|
async test "worktree remove refuses uncommitted changes, naming them; --force removes" {
  let exe = binary()
  let dir = @scratch.dir("wt-dirty")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let (c1, o1, e1) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "dirty", "--branch", "wt-dirty",
      "--rev", "HEAD",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c1, e1), (0, ""))
  let a1 : @core.Answer = @json.from_json(@json.parse(o1))
  guard a1 is WorktreeCreated(path=wt) else {
    fail("expected WorktreeCreated, got \{o1}")
  }
  @fs.write_text("\{wt}/README.md", "changed\n", create_mode=CreateOrTruncate)
  @fs.write_text("\{wt}/new.txt", "new\n", create_mode=CreateOrTruncate)

  // 1. Refused while it holds a modified and an untracked file: both named, the tree kept.
  let (c2, o2, e2) = run(
    ["worktree", "remove", "--path", wt],
    exe~,
    extra_env=env,
  )
  assert_eq((c2, e2), (3, ""))
  let refused : @core.Answer = @json.from_json(@json.parse(o2))
  guard refused is Refused(faults~, ..) && faults.length() == 1 else {
    fail("expected Refused, got \{o2}")
  }
  assert_eq(faults[0].code, Dirty)
  assert_true(faults[0].message.contains("README.md"), msg=o2)
  assert_true(faults[0].message.contains("new.txt"), msg=o2)
  assert_true(faults[0].fix.contains("--force"), msg=o2)
  assert_true(@fs.exists("\{wt}/new.txt"))
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 1)

  // 2. `--force` removes it anyway.
  let (c3, o3, e3) = run(
    ["worktree", "remove", "--path", wt, "--force"],
    exe~,
    extra_env=env,
  )
  assert_eq((c3, e3), (0, ""))
  assert_eq(@json.parse(o3), { "ok": true })
  assert_false(@fs.exists(wt))
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 0)

  // 3. Removing a path that is already gone succeeds without `--force`.
  let (c4, o4, e4) = run(
    ["worktree", "remove", "--path", wt],
    exe~,
    extra_env=env,
  )
  assert_eq((c4, e4), (0, ""))
  assert_eq(@json.parse(o4), { "ok": true })

  // 4. Removing an unstatable path (ENOTDIR from `@fs.exists`) also skips `git status`.
  let not_a_dir = "\{dir}/not-a-dir"
  @fs.write_text(not_a_dir, "file", create_mode=CreateOrTruncate)
  let (c5, o5, e5) = run(
    ["worktree", "remove", "--path", "\{not_a_dir}/child"],
    exe~,
    extra_env=env,
  )
  assert_eq((c5, e5), (0, ""))
  assert_eq(@json.parse(o5), { "ok": true })
}

///|
async test "worktree --help says remove refuses uncommitted changes and --force removes them" {
  let (code, out, err) = run(["worktree", "--help"])
  assert_eq((code, err), (0, ""))
  assert_true(
    out.contains("refuses a worktree with uncommitted changes"),
    msg=out,
  )
  assert_true(out.contains("--force"), msg=out)
}

///|
/// The path `worktree create` answers for a new worktree of `repo` at HEAD.
async fn create_worktree(
  exe : String,
  env : Map[String, String],
  repo : String,
  name : String,
  branch : String,
) -> String {
  let (c, o, e) = run(
    [
      "worktree", "create", "--repo", repo, "--name", name, "--branch", branch, "--rev",
      "HEAD",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq((c, e), (0, ""), msg=o)
  let a : @core.Answer = @json.from_json(@json.parse(o))
  guard a is WorktreeCreated(path~) else {
    fail("expected WorktreeCreated, got \{o}")
  }
  path
}

///|
/// The worktrees git holds a record of in `repo`.
async fn git_worktrees(repo : String) -> String {
  @process.run(
    "git",
    ["-C", repo, "worktree", "list", "--porcelain"],
    stdout=Collect,
    stderr=Collect,
  ).stdout_text()
}

///|
async test "worktree create drops no git record but a stale one of its own path" {
  let exe = binary()
  let dir = @fs.realpath(@scratch.dir("wt-stale"))
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let first = create_worktree(exe, env, repo, "first", "wt-first")
  let other = create_worktree(exe, env, repo, "other", "wt-other")
  @fs.remove(first, recursive=true)
  @fs.remove(other, recursive=true)

  let _ = create_worktree(exe, env, repo, "third", "wt-third")
  let listed = git_worktrees(repo)
  assert_true(listed.contains(first), msg=listed)
  assert_true(listed.contains(other), msg=listed)

  assert_eq(create_worktree(exe, env, repo, "first", "wt-first"), first)
  assert_true(@fs.exists("\{first}/README.md"))
  let listed = git_worktrees(repo)
  assert_true(listed.contains(other), msg=listed)

  // A live worktree at the same path is refused without wiping its files.
  @fs.write_text("\{first}/keep.txt", "keep\n", create_mode=CreateOrTruncate)
  let (c, o, _) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "first", "--branch", "wt-first-live",
      "--rev", "HEAD",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq(c, 1, msg=o)
  assert_true(@fs.exists("\{first}/keep.txt"))

  // When the parent directory cannot be traversed (`@fs.exists` raises EACCES),
  // `create` refuses without dropping the live worktree's git record.
  let parent = "\{wt_root}/web"
  let _ = @process.run("chmod", ["000", parent])
  defer @async.protect_from_cancel(() => {
    let _ = @process.run("chmod", ["755", parent], accepted_exit_code=_ => true)
  })
  let (c, o, _) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "first", "--branch", "wt-first-eacces",
      "--rev", "HEAD",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq(c, 1, msg=o)
  let listed = git_worktrees(repo)
  assert_true(listed.contains(first), msg=listed)
  let _ = @process.run("chmod", ["755", parent])

  // A branch the stale record of another path holds is refused, naming that
  // path; removing it frees the branch.
  let (c, o, _) = run(
    [
      "worktree", "create", "--repo", repo, "--name", "fourth", "--branch", "wt-other",
      "--rev", "HEAD",
    ],
    exe~,
    extra_env=env,
  )
  assert_eq(c, 1, msg=o)
  assert_true(o.contains(other), msg=o)
  let (c, o, _) = run(
    ["worktree", "remove", "--path", other],
    exe~,
    extra_env=env,
  )
  assert_eq(c, 0, msg=o)
  let _ = create_worktree(exe, env, repo, "fourth", "wt-other")
}

///|
async test "worktree create over a live worktree is refused, its work and git record kept" {
  let exe = binary()
  let dir = @scratch.dir("wt-live")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  // The path git records: under a symlink, as macOS's $TMPDIR is, it could
  // not match the worktree once the parent is unreadable.
  let (script, repo, wt_root) = fake_env(@fs.realpath(dir))
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let live = create_worktree(exe, env, repo, "live", "wt-live")
  @fs.write_text("\{live}/new.txt", "new\n", create_mode=CreateOrTruncate)
  let parent = "\{wt_root}/web"
  // The scratch directory is removable again, whatever fails below.
  defer @async.protect_from_cancel(() => {
    let _ = @process.run("chmod", ["700", parent])
  })
  // Readable, then not: whether the path exists cannot be told (EACCES), and
  // git would take the worktree for one gone from disk.
  for mode in ["700", "000"] {
    let _ = @process.run("chmod", [mode, parent])
    let (c, o, _) = run(
      [
        "worktree", "create", "--repo", repo, "--name", "live", "--branch", "wt-live",
        "--rev", "HEAD",
      ],
      exe~,
      extra_env=env,
    )
    let _ = @process.run("chmod", ["700", parent])
    assert_eq(c, 1, msg=o)
    assert_true(@fs.exists("\{live}/new.txt"), msg=mode)
    let listed = git_worktrees(repo)
    assert_true(listed.contains(live), msg="\{mode}: \{listed}")
  }
}

///|
async test "worktree remove drops only its own record from git, its directory already gone or left to the fallback" {
  let exe = binary()
  let dir = @scratch.dir("wt-gone")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let wts : Array[String] = []
  for name in ["gone", "other", "broken"] {
    wts.push(create_worktree(exe, env, repo, name, "wt-\{name}"))
  }
  let (gone, other, broken) = (wts[0], wts[1], wts[2])
  @fs.remove(gone, recursive=true)
  @fs.remove(other, recursive=true)
  // Without its `.git` file git refuses to remove it while it is on disk.
  @fs.remove("\{broken}/.git")

  // A list answers no missing worktree, and leaves `remove` what it needs.
  let (c, o, e) = run(["worktree", "list"], exe~, extra_env=env)
  assert_eq((c, e), (0, ""), msg=o)
  assert_eq(@json.parse(o), {
    "worktrees": [
      { "path": ToJson::to_json(broken), "name": "broken", "comment": "" },
    ],
  })

  // `gone` twice: no `--force`, as a tree already gone has nothing uncommitted
  // to keep, and a path git holds no record of is a success.
  for
    args in [
      ["worktree", "remove", "--path", gone],
      ["worktree", "remove", "--path", gone],
      ["worktree", "remove", "--path", broken, "--force"],
    ] {
    let (c, o, e) = run(args, exe~, extra_env=env)
    assert_eq((c, e), (0, ""), msg=o)
    assert_eq(@json.parse(o), { "ok": true })
  }
  assert_false(@fs.exists(broken))
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 1)
  let listed = git_worktrees(repo)
  assert_false(listed.contains(gone), msg=listed)
  assert_false(listed.contains(broken), msg=listed)
  assert_true(listed.contains(other), msg=listed)
  let _ = create_worktree(exe, env, repo, "again", "wt-gone")
}

///|
async test "worktree remove of a path whose existence cannot be read is not refused" {
  let exe = binary()
  let dir = @scratch.dir("wt-notdir")
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, _, wt_root) = fake_env(dir, with_git=false)
  let file = "\{dir}/README.md"
  @fs.write_text(file, "hello\n", create_mode=CreateOrTruncate)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  // Under a regular file, so reading whether it exists fails (ENOTDIR).
  let (c, o, e) = run(
    ["worktree", "remove", "--path", "\{file}/wt"],
    exe~,
    extra_env=env,
  )
  assert_eq((c, e), (0, ""), msg=o)
  assert_eq(@json.parse(o), { "ok": true })
  assert_true(@fs.exists(file))
}

///|
/// Whether `listed` (from `git worktree list --porcelain`) holds `path`.
fn lists_worktree(listed : String, path : String) -> Bool {
  listed.contains("worktree \{path}\n")
}

///|
async test "worktree remove leaves git no record, the repo given relative or the path with a trailing slash, the directory there or gone" {
  let exe = binary()
  let dir = @fs.realpath(@scratch.dir("wt-record"))
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  // `--repo web`, read from `dir`: the record must not depend on where
  // `remove` later runs.
  let created : Array[String] = []
  for name in ["rel-there", "rel-gone", "slash-there", "slash-gone"] {
    let relative = name.has_prefix("rel")
    let r = @process.run(
      exe,
      [
        "worktree",
        "create",
        "--repo",
        if relative {
          "web"
        } else {
          repo
        },
        "--name",
        name,
        "--branch",
        "wt-\{name}",
        "--rev",
        "HEAD",
      ],
      extra_env=env,
      cwd=dir,
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
    let (c, o, e) = (r.exit_code, r.stdout_text(), r.stderr_text())
    assert_eq((c, e), (0, ""), msg=o)
    let a : @core.Answer = @json.from_json(@json.parse(o))
    guard a is WorktreeCreated(path~) else { fail("expected a path, got \{o}") }
    created.push(path)
  }
  for i, name in ["rel-there", "rel-gone", "slash-there", "slash-gone"] {
    let path = created[i]
    if name.has_suffix("gone") {
      @fs.remove(path, recursive=true)
    }
    let given = if name.has_prefix("slash") { "\{path}/" } else { path }
    let (c, o, e) = run(
      ["worktree", "remove", "--path", given],
      exe~,
      extra_env=env,
    )
    assert_eq((c, e), (0, ""), msg="\{name}: \{o}")
    assert_false(@fs.exists(path), msg=name)
    let listed = git_worktrees(repo)
    assert_false(lists_worktree(listed, path), msg="\{name}: \{listed}")
    let deleted = @process.run(
      "git",
      ["-C", repo, "branch", "-D", "wt-\{name}"],
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
    assert_eq(deleted.exit_code, 0, msg="\{name}: \{deleted.stderr_text()}")
  }
  assert_eq(@fs.readdir("\{wt_root}/.meta").length(), 0)
}

///|
async test "worktree remove leaves git no record when an older meta record names its repo relative to elsewhere" {
  let exe = binary()
  let dir = @fs.realpath(@scratch.dir("wt-old-rel"))
  defer @async.protect_from_cancel(() => @scratch.remove(dir))
  let (script, repo, wt_root) = fake_env(dir)
  let env = { "FACTORIUM_REX_BIN": script, "FACTORIUM_REX_WORKTREES": wt_root }
  let path = create_worktree(exe, env, repo, "old", "wt-old")
  // A record written before `create` kept its repo absolute: `web`, read
  // from `dir`, names nothing from where `remove` runs.
  let metas = @fs.readdir("\{wt_root}/.meta")
  assert_eq(metas.length(), 1)
  let meta_file = "\{wt_root}/.meta/\{metas[0]}"
  guard @json.parse(@fs.read_text(meta_file)) is Object(m) else {
    fail("meta is not an object")
  }
  m["repo"] = "web"
  @fs.write_text(
    meta_file,
    Json::object(m).stringify(),
    create_mode=CreateOrTruncate,
  )
  let (c, o, e) = run(
    ["worktree", "remove", "--path", path],
    exe~,
    extra_env=env,
  )
  assert_eq((c, e), (0, ""), msg=o)
  assert_false(@fs.exists(path))
  let listed = git_worktrees(repo)
  assert_false(lists_worktree(listed, path), msg=listed)
}

///|
/// The request `argv` asks, or the refusal's message.
fn asked(argv : Array[String]) -> Result[@core.Request, String] {
  match manual().parse(argv) {
    Run(command, args) =>
      Ok(request(command, args)) catch {
        Usage(why) => Err(why)
      }
    Refused(why) => Err(why)
    Answer(_) => Err("help")
  }
}

///|
test "a verb's request holds what it was given, or names the first argument it lacks" {
  assert_eq(
    asked(["worktree", "create", "--repo", "/r", "--branch", "b"]),
    Err("`worktree create` requires `--name`"),
  )
  // An empty comment is one given, which clears it; no name leaves it alone.
  assert_eq(
    asked(["worktree", "set", "--path", "/w", "--comment", ""]),
    Ok(WorktreeSet(path="/w", name=None, comment=Some(""))),
  )
  assert_eq(
    asked(["worktree", "remove", "--path", "/w", "--force"]),
    Ok(WorktreeRemove(path="/w", force=true)),
  )
  assert_eq(
    asked(["terminal", "ready", "--handle", "h"]),
    Ok(TerminalReady(handle="h", timeout=60)),
  )
  let run = ["terminal", "run", "--dir", "/d", "--title", "t", "--command", "c"]
  assert_eq(
    asked(run),
    Ok(TerminalRun(dir="/d", title="t", command="c", group=None, timeout=None)),
  )
  assert_eq(
    asked([..run, "--timeout", "0"]),
    Err("`--timeout` must be a positive integer"),
  )
  assert_eq(
    asked(["terminal", "screen", "--handle", "h", "--lines", "many"]),
    Err("`--lines` must be a positive integer"),
  )
}
