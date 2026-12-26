///|
/// Who runs a command: the agent.
let by_the_agent : String = "Run by the agent"

///|
/// The binary's commands, each answering its help.
enum Command {
  Doctor
  Worktree
  Terminal
  Help
}

///|
impl @help.Command for Command with fn help(self) {
  match self {
    Doctor =>
      @help.CommandHelp::new(
        "doctor",
        group=by_the_agent,
        text=(
          #|Says whether this machine can run `factorium-rex`: checks `git`, `rex`, and Rex server reachability without changing anything.
          #|
          #|Answers `{"findings": [{"finding": "…", "fix": "…"}]}`, empty when there is nothing to fix.
        ),
      )
    Worktree =>
      @help.CommandHelp::new(
        "worktree",
        group=by_the_agent,
        text=(
          #|Creates, lists, updates, clears and removes git worktrees managed by `factorium-rex`.
          #|
          #|Answers one JSON object per verb: `{"path": "…"}` for `create`, `{"worktrees": [{"path", "name", "comment"}]}` for `list`, and `{"ok": true}` for `set`, `remove` and `clear`.
        ),
        args=[
          @help.Arg::positional("verb", help="The worktree operation to run.", values=[
            (
              "create", "Creates a git worktree from `--repo` at `--rev` on `--branch`.",
            ),
            (
              "list", "Lists every worktree managed by `factorium-rex` whose directory exists. `worktree remove --path` clears what git still records of one whose directory is gone.",
            ),
            ("set", "Updates `--name` and/or `--comment` metadata on `--path`."),
            (
              "remove", "Closes terminals in `--path` and removes the git worktree. It refuses a worktree with uncommitted changes (`git status --porcelain` not empty), naming each file, and keeps it; `--force` removes it anyway.",
            ),
            ("clear", "Closes every Rex terminal whose cwd is inside `--path`."),
          ]),
          @help.Arg::option(
            "repo",
            help="Repository path (for `create`).",
            value_name="PATH",
          ),
          @help.Arg::option(
            "name",
            help="Display name (for `create` or `set`).",
            value_name="NAME",
          ),
          @help.Arg::option(
            "branch",
            help="Branch name to create (for `create`).",
            value_name="BRANCH",
          ),
          @help.Arg::option(
            "rev",
            help="Base commit or ref (for `create`).",
            value_name="REV",
          ),
          @help.Arg::option(
            "comment",
            help="Worktree comment (for `create` or `set`).",
            value_name="TEXT",
          ),
          @help.Arg::option(
            "path",
            help="Worktree path (for `set`, `remove`, `clear`).",
            value_name="PATH",
          ),
          @help.Arg::flag(
            "force",
            help="Removes the worktree even with uncommitted changes, discarding them (for `remove`).",
          ),
        ],
      )
    Terminal =>
      @help.CommandHelp::new(
        "terminal",
        group=by_the_agent,
        text=(
          #|Opens, runs, inspects, types at, lists and closes Rex terminal blocks.
          #|
          #|Answers one JSON object per verb: `{"handle": "…"}` for `open`, `{"exit_code": <int|null>, "timed_out": <bool>, "output": "…"}` for `run`, `{"delivery": "submitted"|"queued"}` for `deliver`, `{"status": "running", "lines": […]}` or `{"status": "exited"}` for `screen`, `{"terminals": [{"handle", "title"}]}` for `list`, and `{"ok": true}` for `ready`, `send`, `press` and `close`.
          #|
          #|**Readiness, input delivery, and OSC 7501.** `ready`, `press`, and `deliver` inspect Rex's `program_status` block method (OSC 7501), reading `state` from the root record in `records` (missing, `null`, or empty `id`), or else the first record. `ready` polls every 500 ms until the process exits or `--timeout` elapses (refusal `backend`), succeeding once `program_status` reports `idle`, `done`, `blocked`, or `error`, or two consecutive non-empty screen captures match. `send` and `deliver` query Rex's `modes` method for DEC mode 2004 (`bracketed_paste`): when enabled, they strip embedded `\x1b[201~` and wrap `--text` in `\x1b[200~`…`\x1b[201~` without splitting either marker across chunks; they write UTF-8-safe chunks of at most 500 bytes to `rex send` over stdin (unbracketed if `modes` is off or fails), sleep 80 ms, then send Enter with `rex send-key enter`. `press` sends raw `--key` unbracketed with no Enter and settles up to 1.5 s polling `program_status` every 250 ms for `idle`. `deliver` sends any `--interrupt` raw and settles up to 1 s for `idle`, sends `--text` and Enter as `send` does, then polls `program_status` every 200 ms for up to 1 s: `working` answers `{"delivery": "submitted"}`, otherwise `{"delivery": "queued"}`.
          #|
          #|**What outlives a closed block.** `run` (its command exited, `--timeout` passed, or itself ended by a signal) and `close` end processes only by closing the block, which reaches the command's own process group and nothing else. Closed while the command runs, that group gets SIGHUP, and a member that ignores it is ended too. Once the command has exited by itself, what it left in its group gets SIGHUP only, so one that ignores it lives on. A process in a group of its own (`setpgid`) or a session of its own (`setsid`) gets no signal and lives on in every case.
          #|
          #|To find those left: the `--command` line's `$$` is the block's session id, which every process it started keeps, in a group of its own or not, unless it called `setsid`. Write it to a file (`--command 'echo $$ > sid; …'`), then compare each pid's `getsid(pid)` with it; macOS `pgrep` has no option for it.
        ),
        args=[
          @help.Arg::positional("verb", help="The terminal operation to run.", values=[
            (
              "open", "Opens a non-focused Rex split (labelled `--title`) in session `factorium`, window for `--group` (default `watch`), running `--command`.",
            ),
            (
              "run", "Runs `--command` in a non-focused Rex split in session `factorium`, window for `--group` (default `watch`), waits for exit or `--timeout`, captures output, and closes the block when it finishes or is ended (SIGTERM, SIGINT, SIGHUP). `exit_code` is the command's own: the line runs by `/bin/sh -c`, its exit status passed back, so `exec env 'VAR=…' cmd` and `exit 3` both answer that code. When `--timeout` passes, the block is closed, the command gets SIGHUP, and the answer is `exit_code: null, timed_out: true` with the screen so far.",
            ),
            (
              "ready", "Polls every 500 ms until `--handle` reports OSC 7501 `program_status` `idle`, `done`, `blocked`, or `error` (root record), or two consecutive non-empty screens match; refuses `backend` on exit or `--timeout`.",
            ),
            (
              "send", "Types `--text` (bracketed-paste wrapped when DEC mode 2004 is set, in <=500-byte stdin chunks) into `--handle`, sleeps 80 ms, then sends Enter.",
            ),
            (
              "press", "Sends raw unbracketed `--key` without Enter to `--handle` and settles up to 1.5 s for OSC 7501 `idle`.",
            ),
            (
              "deliver", "Optionally sends raw `--interrupt` and settles up to 1 s for `idle`, sends `--text` and Enter as `send` does, then polls up to 1 s for OSC 7501 `working` (`submitted`) else answers `queued`.",
            ),
            ("screen", "Reads the rendered screen of `--handle`."),
            (
              "list", "Lists live terminals opened by `factorium-rex` with `terminal open` in session `factorium`, dropping stale records.",
            ),
            ("close", "Closes `--handle`."),
          ]),
          @help.Arg::option(
            "dir",
            help="Working directory (for `open` or `run`).",
            value_name="PATH",
          ),
          @help.Arg::option(
            "title",
            help="Block label (for `open` or `run`).",
            value_name="TITLE",
          ),
          @help.Arg::option(
            "command",
            help="Command line to run, by `/bin/sh -c` in `--dir` (for `open` or `run`).",
            value_name="LINE",
          ),
          @help.Arg::option(
            "group",
            help="Window group in session `factorium`: `factorium:<name>` uses window `<name>`, `factorium` or omitted uses `watch`.",
            value_name="GROUP",
          ),
          @help.Arg::option(
            "handle",
            help="Rex block ID handle.",
            value_name="HANDLE",
          ),
          @help.Arg::option(
            "timeout",
            help="Wait timeout in seconds (for `ready`, default 60; optional for `run`).",
            value_name="SECS",
          ),
          @help.Arg::option(
            "text",
            help="Text to send (for `send` or `deliver`).",
            value_name="TEXT",
          ),
          @help.Arg::option(
            "key",
            help="Raw key string (for `press`).",
            value_name="KEY",
          ),
          @help.Arg::option(
            "interrupt",
            help="Raw interrupt key sent before `--text` (for `deliver`).",
            value_name="KEY",
          ),
          @help.Arg::option(
            "lines",
            help="Number of screen lines to read (for `screen`, default 200).",
            value_name="N",
          ),
        ],
      )
    Help =>
      @help.CommandHelp::new(
        "help",
        group=by_the_agent,
        text="Shows one topic of this manual, or all of it.",
        args=[
          @help.Arg::positional(
            "topic",
            help="The topic, or `all` for the whole manual; none answers the index.",
            required=false,
          ),
        ],
      )
  }
}

///|
/// The binary's manual, assembled from the help written on each type.
fn manual() -> @help.Help[Command] {
  @help.Help::new(
    @core.binary,
    text=(
      #|Rex server workspace and terminal backend for factorium: manages git worktrees and Rex sessions/windows/blocks behind the factorium backend CLI contract.
      #|
      #|Install with `brew install sunfmin/tap/factorium-rex`; it requires `git`, `rex`, and a reachable Rex server. Set `FACTORIUM_REX_SERVER` (or `$XDG_CONFIG_HOME/factorium-rex/server`) to pass `-S <server>` to `rex`. `factorium` uses `factorium-rex` by default when `factorium settings backend` is unset; installing it does not override an explicit `factorium settings backend factorium-orca` (switch with `factorium settings backend factorium-rex`).
      #|
      #|Every command answers one JSON object on stdout. A refusal is `{"error": "…", "faults": [{"code": "…", "message": "…", "fix": "…"}]}`, its exit code the first fault's; each code is one of:
      #|
      #|{table:refusal}
      #|
      #|Run `factorium-rex doctor` first on a new host.
    ),
    commands=[Doctor, Worktree, Terminal, Help],
  ).table("refusal", @core.Refusal::all())
}

///|
/// Prints `answer` and exits with its code.
fn finish(answer : @core.Answer) -> Unit {
  @output.answer(ToJson::to_json(answer))
  exit(answer)
}

///|
/// Exits with `answer`'s code, once it is printed.
fn exit(answer : @core.Answer) -> Unit {
  let code = answer.exit_code().get()
  if code != 0 {
    @env.exit(code)
  }
}

///|
/// Answers `help`: the index with no topic, else the topic, `all` the whole
/// manual.
fn help(manual : @help.Help[Command], args : @argparse.Matches) -> Unit {
  let topic = value(args, "topic")
  let answer = try {
    if topic == "" {
      manual.index()
    } else {
      manual.topic_help(topic)
    }
  } catch {
    Faults(faults) => return finish(@core.Answer::usage(faults.join("; ")))
  }
  @output.markdown(answer)
}

///|
/// Why a command's arguments are no `Request`.
suberror Usage {
  Usage(String)
}

///|
/// `command`'s `Request`, read from `args`; or the first argument its verb
/// needs and was not given, or that is not what it must be.
fn request(
  command : Command,
  args : @argparse.Matches,
) -> @core.Request raise Usage {
  let verb = value(args, "verb")
  let title = match command {
    Doctor => "doctor"
    Worktree => "worktree \{verb}"
    Terminal => "terminal \{verb}"
    Help => "help"
  }
  let need = fn(name : String) -> String raise Usage {
    let given = value(args, name)
    if given == "" {
      raise Usage("`\{title}` requires `--\{name}`")
    }
    given
  }
  let positive = fn(name : String, text : String) -> Int32 raise Usage {
    guard @core.parse_positive(text) is Some(n) else {
      raise Usage("`--\{name}` must be a positive integer")
    }
    n
  }
  let positive_or = fn(name : String, default : Int32) -> Int32 raise Usage {
    match value(args, name) {
      "" => default
      text => positive(name, text)
    }
  }
  match (command, verb) {
    (Doctor, _) => Doctor
    (Worktree, "create") =>
      WorktreeCreate(
        repo=need("repo"),
        name=need("name"),
        branch=need("branch"),
        rev=need("rev"),
        comment=value(args, "comment"),
      )
    (Worktree, "list") => WorktreeList
    (Worktree, "set") =>
      WorktreeSet(
        path=need("path"),
        name=optional_value(args, "name"),
        comment=optional_value(args, "comment"),
      )
    (Worktree, "remove") =>
      WorktreeRemove(
        path=need("path"),
        force=args.flags.get("force").unwrap_or(false),
      )
    (Worktree, "clear") => WorktreeClear(path=need("path"))
    (Terminal, "open") =>
      TerminalOpen(
        dir=need("dir"),
        title=need("title"),
        command=need("command"),
        group=optional_value(args, "group"),
      )
    (Terminal, "run") =>
      TerminalRun(
        dir=need("dir"),
        title=need("title"),
        command=need("command"),
        group=optional_value(args, "group"),
        timeout=match optional_value(args, "timeout") {
          Some(text) => Some(positive("timeout", text))
          None => None
        },
      )
    (Terminal, "ready") =>
      TerminalReady(
        handle=need("handle"),
        timeout=positive_or("timeout", @core.default_ready_timeout),
      )
    (Terminal, "send") => TerminalSend(handle=need("handle"), text=need("text"))
    (Terminal, "press") => TerminalPress(handle=need("handle"), key=need("key"))
    (Terminal, "deliver") =>
      TerminalDeliver(
        handle=need("handle"),
        text=need("text"),
        interrupt=optional_value(args, "interrupt"),
      )
    (Terminal, "screen") =>
      TerminalScreen(
        handle=need("handle"),
        lines=positive_or("lines", @core.default_screen_lines),
      )
    (Terminal, "list") => TerminalList
    (Terminal, "close") => TerminalClose(handle=need("handle"))
    _ => raise Usage("no request `\{title}`")
  }
}

///|
/// Entry point: parse argv into a `Request`, carry it to `handle`, print its
/// `Answer` with the exit code it derives.
fn main {
  let argv = @env.args()[1:].to_owned()
  if argv == ["--version"] {
    @output.markdown("\{@core.binary} \{version}")
    return
  }
  let manual = manual()
  match manual.parse(argv, env=@env.get_env_vars()) {
    Answer(text) => @output.markdown(text)
    Refused(why) => finish(@core.Answer::usage(why))
    Run(Help, args) => help(manual, args)
    Run(command, args) => {
      let request = request(command, args) catch {
        Usage(why) => return finish(@core.Answer::usage(why))
      }
      @async.run_async_main(async fn() { finish(@service.handle(request)) })
    }
  }
}

///|
/// The one value an argument was given; empty when it was given none.
fn value(args : @argparse.Matches, name : String) -> String {
  match args.values.get(name) {
    Some([value, ..]) => value
    _ => ""
  }
}

///|
/// Optional value: `Some(v)` when present in `args`, else `None`.
fn optional_value(args : @argparse.Matches, name : String) -> String? {
  match args.values.get(name) {
    Some([value, ..]) => Some(value)
    _ => None
  }
}
