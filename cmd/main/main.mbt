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
              "ready", "Waits for `--handle` to be running and settled (or report OSC 7501 `idle`).",
            ),
            ("send", "Types `--text` and Enter into `--handle`."),
            (
              "press", "Sends raw `--key` without Enter to `--handle` and settles briefly.",
            ),
            (
              "deliver", "Types `--text` and Enter, optionally sending `--interrupt` first.",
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
fn required(
  args : @argparse.Matches,
  name : String,
  verb : String,
) -> Result[String, String] {
  let v = value(args, name)
  if v == "" {
    Err("`\{verb}` requires `--\{name}`")
  } else {
    Ok(v)
  }
}

///|
fn parse_worktree(args : @argparse.Matches) -> Result[@core.Request, String] {
  let verb = value(args, "verb")
  match verb {
    "create" => {
      let repo = match required(args, "repo", "worktree create") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let name = match required(args, "name", "worktree create") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let branch = match required(args, "branch", "worktree create") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let rev = match required(args, "rev", "worktree create") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(
        @core.Request::WorktreeCreate(
          repo~,
          name~,
          branch~,
          rev~,
          comment=value(args, "comment"),
        ),
      )
    }
    "list" => Ok(@core.Request::WorktreeList)
    "set" => {
      let path = match required(args, "path", "worktree set") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let name = optional_value(args, "name")
      let comment = optional_value(args, "comment")
      Ok(@core.Request::WorktreeSet(path~, name~, comment~))
    }
    "remove" => {
      let path = match required(args, "path", "worktree remove") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(
        @core.Request::WorktreeRemove(
          path~,
          force=args.flags.get("force").unwrap_or(false),
        ),
      )
    }
    "clear" => {
      let path = match required(args, "path", "worktree clear") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(@core.Request::WorktreeClear(path~))
    }
    _ => Err("unknown worktree verb `\{verb}`")
  }
}

///|
fn parse_terminal(args : @argparse.Matches) -> Result[@core.Request, String] {
  let verb = value(args, "verb")
  match verb {
    "open" | "run" => {
      let label = "terminal \{verb}"
      let dir = match required(args, "dir", label) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let title = match required(args, "title", label) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let command = match required(args, "command", label) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let group = optional_value(args, "group")
      if verb == "open" {
        Ok(@core.Request::TerminalOpen(dir~, title~, command~, group~))
      } else {
        let timeout : Int32? = match optional_value(args, "timeout") {
          None => None
          Some(raw) =>
            match @core.parse_positive(raw, 0) {
              Some(n) if n > 0 => Some(n)
              _ => return Err("`--timeout` must be a positive integer")
            }
        }
        Ok(@core.Request::TerminalRun(dir~, title~, command~, group~, timeout~))
      }
    }
    "ready" => {
      let handle = match required(args, "handle", "terminal ready") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let timeout = match
        @core.parse_positive(
          value(args, "timeout"),
          @core.default_ready_timeout,
        ) {
        Some(n) => n
        None => return Err("`--timeout` must be a positive integer")
      }
      Ok(@core.Request::TerminalReady(handle~, timeout~))
    }
    "send" => {
      let handle = match required(args, "handle", "terminal send") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let text = match required(args, "text", "terminal send") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(@core.Request::TerminalSend(handle~, text~))
    }
    "press" => {
      let handle = match required(args, "handle", "terminal press") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let key = match required(args, "key", "terminal press") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(@core.Request::TerminalPress(handle~, key~))
    }
    "deliver" => {
      let handle = match required(args, "handle", "terminal deliver") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let text = match required(args, "text", "terminal deliver") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(
        @core.Request::TerminalDeliver(
          handle~,
          text~,
          interrupt=optional_value(args, "interrupt"),
        ),
      )
    }
    "screen" => {
      let handle = match required(args, "handle", "terminal screen") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let lines = match
        @core.parse_positive(value(args, "lines"), @core.default_screen_lines) {
        Some(n) => n
        None => return Err("`--lines` must be a positive integer")
      }
      Ok(@core.Request::TerminalScreen(handle~, lines~))
    }
    "list" => Ok(@core.Request::TerminalList)
    "close" => {
      let handle = match required(args, "handle", "terminal close") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      Ok(@core.Request::TerminalClose(handle~))
    }
    _ => Err("unknown terminal verb `\{verb}`")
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
    Run(Doctor, _) =>
      @async.run_async_main(async fn() { finish(@service.handle(Doctor)) })
    Run(Worktree, args) =>
      match parse_worktree(args) {
        Ok(req) =>
          @async.run_async_main(async fn() { finish(@service.handle(req)) })
        Err(why) => finish(@core.Answer::usage(why))
      }
    Run(Terminal, args) =>
      match parse_terminal(args) {
        Ok(req) =>
          @async.run_async_main(async fn() { finish(@service.handle(req)) })
        Err(why) => finish(@core.Answer::usage(why))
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
