///|
/// The binary's name, as its messages write it.
pub let binary : String = "factorium-rex"

///|
/// Default timeout in seconds for `terminal ready`.
pub let default_ready_timeout : Int32 = 60

///|
/// Default line count for `terminal screen`.
pub let default_screen_lines : Int32 = 200

///|
/// A command, as data: what the binary parsed.
#derive(Eq, Debug)
pub(all) enum Request {
  /// `factorium-rex doctor`.
  Doctor
  /// `factorium-rex worktree create`.
  WorktreeCreate(
    repo~ : String,
    name~ : String,
    branch~ : String,
    rev~ : String,
    comment~ : String,
  )
  /// `factorium-rex worktree list`.
  WorktreeList
  /// `factorium-rex worktree set`.
  WorktreeSet(path~ : String, name~ : String?, comment~ : String?)
  /// `factorium-rex worktree remove`: `force` removes it even with
  /// uncommitted changes.
  WorktreeRemove(path~ : String, force~ : Bool)
  /// `factorium-rex worktree clear`.
  WorktreeClear(path~ : String)
  /// `factorium-rex terminal open`.
  TerminalOpen(
    dir~ : String,
    title~ : String,
    command~ : String,
    group~ : String?,
  )
  /// `factorium-rex terminal run`.
  TerminalRun(
    dir~ : String,
    title~ : String,
    command~ : String,
    group~ : String?,
    timeout~ : Int32?,
  )
  /// `factorium-rex terminal ready`.
  TerminalReady(handle~ : String, timeout~ : Int32)
  /// `factorium-rex terminal send`.
  TerminalSend(handle~ : String, text~ : String)
  /// `factorium-rex terminal press`.
  TerminalPress(handle~ : String, key~ : String)
  /// `factorium-rex terminal deliver`.
  TerminalDeliver(handle~ : String, text~ : String, interrupt~ : String?)
  /// `factorium-rex terminal screen`.
  TerminalScreen(handle~ : String, lines~ : Int32)
  /// `factorium-rex terminal list`.
  TerminalList
  /// `factorium-rex terminal close`.
  TerminalClose(handle~ : String)
}

///|
/// What `doctor` found, and the line that fixes it.
#derive(Eq, Debug)
pub(all) struct Finding {
  finding : String
  fix : String
}

///|
/// One worktree as listed by the backend.
#derive(Eq, Debug)
pub(all) struct WorktreeEntry {
  path : String
  name : String
  comment : String
}

///|
/// One live terminal as listed by the backend.
#derive(Eq, Debug)
pub(all) struct TerminalEntry {
  handle : String
  title : String
}

///|
/// Why `factorium-rex` refused a command.
#derive(Eq, Debug)
pub(all) enum Refusal {
  /// The arguments do not parse.
  Usage
  /// An underlying `rex` or `git` command failed.
  Backend
  /// The worktree holds uncommitted changes, which removing it would lose.
  Dirty
}

///|
/// Every refusal, in the order the manual lists them.
pub fn Refusal::all() -> Array[Refusal] {
  [Usage, Backend, Dirty]
}

///|
pub impl @help.Table for Refusal with fn code(self) {
  match self {
    Usage => "usage"
    Backend => "backend"
    Dirty => "dirty"
  }
}

///|
pub impl @help.Table for Refusal with fn help(self) {
  match self {
    Usage =>
      "The arguments do not parse: the message names what is wrong, and the command's `--help` says what it takes."
    Backend =>
      "An underlying `rex` or `git` command failed: check `factorium-rex doctor`."
    Dirty =>
      "`worktree remove` found uncommitted changes in the worktree: the message names each file; commit or move them, or pass `--force` to discard them."
  }
}

///|
/// One reason a command was refused: its code, what happened, its fix.
#derive(Eq, Debug)
pub(all) struct Fault {
  code : Refusal
  message : String
  fix : String
}

///|
/// What a command answers: the one JSON object it prints. Its lists are
/// `FixedArray`s: `moon prove` cannot read an `Array` in an enum's payload.
#derive(Eq, Debug)
pub(all) enum Answer {
  /// `doctor`'s answer: each finding with its fix.
  Doctor(findings~ : FixedArray[Finding])
  /// A mutation succeeded.
  Ok
  /// `worktree create`'s answer: the new worktree path.
  WorktreeCreated(path~ : String)
  /// `worktree list`'s answer: every worktree managed by this backend.
  Worktrees(worktrees~ : FixedArray[WorktreeEntry])
  /// `terminal open`'s answer: the new terminal handle (Rex block ID).
  TerminalOpened(handle~ : String)
  /// `terminal run`'s answer: exit code (or null if closed/signaled/timed out), timeout flag, and captured output.
  TerminalRan(exit_code~ : Int32?, timed_out~ : Bool, output~ : String)
  /// `terminal deliver`'s answer: `"submitted"` or `"queued"`.
  Delivered(delivery~ : String)
  /// `terminal screen`'s answer while running: rendered lines.
  ScreenRunning(lines~ : FixedArray[String])
  /// `terminal screen`'s answer once exited or unknown.
  ScreenExited
  /// `terminal list`'s answer: every live terminal opened by `factorium-rex`.
  Terminals(terminals~ : FixedArray[TerminalEntry])
  /// A refusal, naming every fault at once.
  Refused(error~ : String, faults~ : FixedArray[Fault])
}

///|
/// An exit code: 0 for an answer, 1 to 125 for a refusal, so it never reads
/// as a signal or a shell's own code. Its one constructor checks the bound.
#derive(Eq, Debug)
pub struct ExitCode {
  code : Int32
}

///|
/// The only way to make an exit code: `moon prove` refuses one past 125.
pub fn ExitCode::new(
  code : Int32,
) -> ExitCode where {
  proof_require: 0 <= code && code <= 125,
} {
  { code, }
}

///|
/// The code, for the process to exit with.
pub fn ExitCode::get(self : ExitCode) -> Int32 {
  self.code
}

///|
/// The exit code a command refused for this reason exits with.
pub fn Refusal::exit_code(
  self : Refusal,
) -> ExitCode where {
  proof_ensure: result => 0 <= result.code && result.code <= 125,
} {
  match self {
    Usage => ExitCode::new(2)
    Backend => ExitCode::new(1)
    Dirty => ExitCode::new(3)
  }
}

///|
/// The answer when the arguments did not parse: `message` says why.
pub fn Answer::usage(message : String) -> Answer {
  Answer::refuse(
    Usage,
    message,
    "run `\{binary} --help`, then the command with what it takes",
  )
}

///|
/// The answer when an underlying `rex` or `git` command failed.
pub fn Answer::backend(message : String) -> Answer {
  Answer::refuse(
    Backend,
    message,
    "ensure Rex server and `git` are reachable; run `\{binary} doctor`",
  )
}

///|
/// The answer when `worktree remove` finds `files` uncommitted at `path`.
pub fn Answer::dirty(path : String, files : Array[String]) -> Answer {
  Answer::refuse(
    Dirty,
    "\{path} has uncommitted changes: \{files.join(", ")}",
    "commit or move them, then remove it again; or run `\{binary} worktree remove --path \{path} --force` to discard them",
  )
}

///|
/// The answer refusing for `code`: `message` says what happened, `fix` what
/// to do.
pub fn Answer::refuse(code : Refusal, message : String, fix : String) -> Answer {
  Refused(error=message, faults=[{ code, message, fix, }])
}

///|
/// The exit code: derived here, from the first fault's refusal.
pub fn Answer::exit_code(
  self : Answer,
) -> ExitCode where {
  proof_ensure: result => 0 <= result.code && result.code <= 125,
} {
  match self {
    Refused(faults~, ..) =>
      if faults.length() > 0 {
        faults[0].code.exit_code()
      } else {
        ExitCode::new(1)
      }
    _ => ExitCode::new(0)
  }
}

///|
/// Parses a positive integer option with a fallback default.
pub fn parse_positive(text : String, default : Int32) -> Int32? {
  if text == "" {
    return Some(default)
  }
  let mut acc : Int32 = 0
  for ch in text {
    if ch < '0' || ch > '9' {
      return None
    }
    let digit = ch.to_int() - '0'.to_int()
    if acc > (2147483647 - digit) / 10 {
      return None
    }
    acc = acc * 10 + digit
  }
  if acc <= 0 {
    None
  } else {
    Some(acc)
  }
}

///|
/// Turns a label or path component into a safe directory/file slug.
pub fn sanitize_slug(name : String) -> String {
  let out = StringBuilder()
  let mut prev_dash = false
  for ch in name {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '-' ||
      ch == '_' ||
      ch == '.'
    if ok {
      out.write_char(ch)
      prev_dash = false
    } else if !prev_dash {
      out.write_char('-')
      prev_dash = true
    }
  }
  let s = out.to_string().trim(chars="-.").to_owned()
  if s == "" {
    "worktree"
  } else {
    s
  }
}

///|
/// Extracts the last path component of `path` (ignoring trailing slashes).
pub fn basename(path : String) -> String {
  let trimmed = path.trim_end(chars="/").to_owned()
  let parts = trimmed.split("/").to_array()
  match parts.last() {
    Some(last) if last != "" => last.to_owned()
    _ => "repo"
  }
}

///|
/// Returns the last `max_lines` lines of `text` (dropping a trailing empty
/// line caused by a final newline).
pub fn tail_lines(text : String, max_lines : Int32) -> FixedArray[String] {
  let trimmed = if text.has_suffix("\n") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
  let all = trimmed.split("\n").map(v => v.to_owned()).to_array()
  let limit = if max_lines <= 0 { 1 } else { max_lines.to_int() }
  let start = if all.length() > limit { all.length() - limit } else { 0 }
  let out : Array[String] = []
  for i = start; i < all.length(); i = i + 1 {
    out.push(all[i])
  }
  FixedArray::from_array(out)
}

///|
/// Reads the root/active OSC 7501 `state` from `com.superlogical.terminal.program_status`
/// JSON, if any program in the terminal has reported one.
pub fn program_status_state(json : Json) -> String? {
  guard json is Object(root) && root.get("records") is Some(Array(records)) else {
    return None
  }
  if records.is_empty() {
    return None
  }
  // Prefer the root record (no `id` or empty `id`), else the first record.
  for rec in records {
    if rec is Object(m) {
      let is_root = match m.get("id") {
        None | Some(Null) | Some(String("")) => true
        _ => false
      }
      if is_root {
        if m.get("state") is Some(String(state)) {
          return Some(state)
        }
      }
    }
  }
  match records[0] {
    Object(m) =>
      match m.get("state") {
        Some(String(state)) => Some(state)
        _ => None
      }
    _ => None
  }
}

///|
/// The single Rex session label `factorium-rex` uses on a host.
pub let factorium_session : String = "factorium"

///|
/// Maps `--group` to the window label inside the single `factorium` session.
/// `"factorium:<checkout>"` -> `"<checkout>"`; `"factorium"`, `""`, or `None`
/// -> `"watch"`.
pub fn window_label_for_group(group : String?) -> String {
  match group {
    None | Some("") | Some("factorium") | Some("factorium:") => "watch"
    Some(g) =>
      if g.has_prefix("factorium:") {
        g["factorium:".length():].to_owned()
      } else {
        g
      }
  }
}

///|
/// Where to place the next split in an existing Rex window: the anchor block
/// ID (largest by area) and direction (`"right"` or `"below"`).
#derive(Eq, Debug)
pub(all) struct SplitPlan {
  anchor : String
  direction : String
}

///|
fn walk_layout(node : Json, on_leaf : (String, Double) -> Unit) -> Int32 {
  guard node is Object(nm) else { return 0 }
  if nm.get("block_id") is Some(String(bid)) && bid != "" {
    let area = match nm.get("rect") {
      Some(Array([_, _, Number(w, ..), Number(h, ..)])) => w * h
      _ => 0.0
    }
    on_leaf(bid, area)
    return 0
  }
  guard nm.get("split") is Some(Object(sm)) else { return 0 }
  let mut balance : Int32 = match sm.get("direction") {
    Some(String("horizontal")) => 1
    Some(String("vertical")) => -1
    _ => 0
  }
  if sm.get("before") is Some(before) {
    balance = balance + walk_layout(before, on_leaf)
  }
  if sm.get("after") is Some(after) {
    balance = balance + walk_layout(after, on_leaf)
  }
  balance
}

///|
/// Plans the next split for `window_label` from a Rex `session inspect --json`
/// reply, or `None` when the window does not exist (or has no blocks).
pub fn plan_window_split(
  session_json : Json,
  window_label : String,
) -> SplitPlan? {
  guard session_json is Object(root) &&
    root.get("windows") is Some(Array(windows)) else {
    return None
  }
  for w in windows {
    guard w is Object(wm) &&
      wm.get("label") is Some(String(lbl)) &&
      lbl == window_label else {
      continue
    }
    let mut best : (String, Double)? = None
    let mut balance : Int32 = 0
    if wm.get("layers") is Some(Array(layers)) {
      let mut chosen : Json? = None
      for l in layers {
        if l is Object(lm) && lm.get("layout") is Some(layout) {
          chosen = Some(layout)
          if lm.get("kind") is Some(String("tiled")) {
            break
          }
        }
      }
      if chosen is Some(layout) {
        balance = walk_layout(layout, (bid, area) => {
          match best {
            Some((_, best_area)) if area <= best_area + 1.0e-9 => ()
            _ => best = Some((bid, area))
          }
        })
      }
    }
    return match best {
      Some((anchor, _)) =>
        Some({
          anchor,
          direction: if balance <= 0 {
            "right"
          } else {
            "below"
          },
        })
      None =>
        match wm.get("focused_block_id") {
          Some(String(bid)) if bid != "" =>
            Some({ anchor: bid, direction: "right", })
          _ => None
        }
    }
  }
  None
}

///|
/// Collects every live block ID reported in a Rex `session inspect --json` reply.
pub fn session_block_ids(session_json : Json) -> Map[String, Bool] {
  let seen : Map[String, Bool] = Map([])
  fn add(id : String) -> Unit {
    if id != "" {
      seen.set(id, true)
    }
  }

  guard session_json is Object(root) &&
    root.get("windows") is Some(Array(windows)) else {
    return seen
  }
  for w in windows {
    guard w is Object(wm) else { continue }
    if wm.get("focused_block_id") is Some(String(bid)) {
      add(bid)
    }
    guard wm.get("layers") is Some(Array(layers)) else { continue }
    for l in layers {
      guard l is Object(lm) else { continue }
      if lm.get("blocks") is Some(Array(blocks)) {
        for b in blocks {
          if b is Object(bm) && bm.get("block_id") is Some(String(bid)) {
            add(bid)
          }
        }
      }
      if lm.get("layout") is Some(layout) {
        let _ = walk_layout(layout, (bid, _) => add(bid))
      }
    }
  }
  seen
}

///|
/// One transient `terminal run` marker stored under `.runs/`.
/// `pid` is `None` for legacy markers without a pid (treated as stale).
#derive(Eq, Debug)
pub(all) struct RunMarker {
  handle : String
  pid : Int32?
}

///|
/// Encodes a run marker with its block handle and owning process id.
pub fn format_run_marker(handle : String, pid : Int32) -> String {
  Json::object({
    "handle": ToJson::to_json(handle),
    "pid": ToJson::to_json(pid),
  }).stringify()
}

///|
/// Parses a run marker file's text. JSON objects carry `handle` and optional
/// positive `pid`; legacy plain-text markers carry only `handle` with `pid = None`.
pub fn parse_run_marker(raw : String) -> RunMarker? {
  let trimmed = raw.trim().to_owned()
  if trimmed == "" {
    return None
  }
  let parsed : Json? = Some(@json.parse(trimmed)) catch { _ => None }
  guard parsed is Some(Object(m)) else {
    return Some({ handle: trimmed, pid: None, })
  }
  guard m.get("handle") is Some(String(h)) else { return None }
  let handle = h.trim().to_owned()
  if handle == "" {
    return None
  }
  let pid = match m.get("pid") {
    Some(Number(n, ..)) if n >= 1.0 &&
      n <= 2147483647.0 &&
      n.to_int().to_double() == n => Some(n.to_int())
    _ => None
  }
  Some({ handle, pid, })
}

///|
/// Whether a Rex terminal process is still running or has exited.
#derive(Eq, Debug)
pub(all) enum ProcessState {
  /// The terminal process has no `last_exit` yet.
  Running
  /// The terminal process exited; `exit_code` is `None` when terminated by a
  /// signal (Rex reports `-1`) or when no numeric exit code was recorded.
  Exited(exit_code~ : Int32?)
}

///|
/// Reads the running/exited state from a Rex `process` block method reply.
pub fn process_state(json : Json) -> ProcessState {
  guard json is Object(m) else { return Running }
  match m.get("last_exit") {
    None | Some(Null) => Running
    Some(Object(le)) =>
      match le.get("exit_code") {
        Some(Number(n, ..)) if n >= 0.0 => Exited(exit_code=Some(n.to_int()))
        _ => Exited(exit_code=None)
      }
    Some(_) => Exited(exit_code=None)
  }
}

///|
/// POSIX `/bin/sh -c` wrapper that emits OSC 7501 `working` status for
/// `factorium` and replaces itself with `/bin/sh -c "$1"`.
pub fn run_shell_wrapper() -> String {
  "printf '\\033]7501;state=working:app=factorium\\007'; exec /bin/sh -c \"$1\""
}

///|
/// Whether an error message from `rex` indicates the target block or session
/// no longer exists.
pub fn is_not_found_error(msg : String) -> Bool {
  let lower = msg.to_lower()
  lower.contains("not_found") ||
  lower.contains("not found") ||
  lower.contains("no such") ||
  lower.contains("unknown block") ||
  lower.contains("unknown session")
}

///|
/// Reads whether DEC mode 2004 (`bracketed_paste`) is enabled in a Rex
/// `modes` block method reply.
pub fn bracketed_paste_enabled(json : Json) -> Bool {
  guard json is Object(root) && root.get("modes") is Some(Array(modes)) else {
    return false
  }
  for mode in modes {
    if mode is Object(m) && m.get("set") is Some(True) {
      if m.get("name") is Some(String("bracketed_paste")) ||
        m.get("number") is Some(Number(2004.0, ..)) {
        return true
      }
    }
  }
  false
}

///|
/// Splits `text` into UTF-8-safe chunks each at most `max_chunk_bytes` UTF-8
/// bytes (default 500, keeping two coalesced chunks under macOS's 1022-byte
/// PTY read buffer). When `bracketed` is true, strips embedded `\x1b[201~`
/// sequences and wraps the payload in `\x1b[200~` .. `\x1b[201~` without
/// splitting either marker across chunks.
pub fn prepare_send_chunks(
  text : String,
  bracketed~ : Bool,
  max_chunk_bytes~ : Int32 = 500,
) -> Array[String] {
  if text == "" {
    return []
  }
  let limit = if max_chunk_bytes < 10 { 10 } else { max_chunk_bytes.to_int() }
  let (paste_start, paste_end) = ("\u{1b}[200~", "\u{1b}[201~")
  let mut body = text
  while bracketed && body.contains(paste_end) {
    body = body.replace_all(old=paste_end, new="")
  }
  let chunks : Array[String] = []
  let mut buf = StringBuilder()
  let mut cur = 0
  fn flush_if_full(n : Int32) -> Unit {
    if cur + n > limit && cur > 0 {
      chunks.push(buf.to_string())
      buf = StringBuilder()
      cur = 0
    }
  }

  if bracketed {
    buf.write_string(paste_start)
    cur = 6
  }
  for ch in body {
    let n = char_utf8_len(ch)
    flush_if_full(n)
    buf.write_char(ch)
    cur = cur + n
  }
  if bracketed {
    flush_if_full(6)
    buf.write_string(paste_end)
    cur = cur + 6
  }
  if cur > 0 {
    chunks.push(buf.to_string())
  }
  chunks
}

///|
fn char_utf8_len(ch : Char) -> Int32 {
  let cp = ch.to_int()
  if cp <= 0x7F {
    1
  } else if cp <= 0x7FF {
    2
  } else if cp <= 0xFFFF {
    3
  } else {
    4
  }
}

///|
/// Returns the UTF-8 byte length of `text`. When `unaligned` is true (an
/// arbitrary non-zero Rex `blob_read` seek offset), up to 3 leading U+FFFD
/// replacement characters count as 1 raw continuation byte each instead of 3.
pub fn utf8_byte_len(text : String, unaligned~ : Bool = false) -> Int64 {
  let mut n : Int64 = 0L
  let mut lead = 0
  let mut at_start = unaligned
  for ch in text {
    if at_start && ch == '\u{FFFD}' && lead < 3 {
      lead = lead + 1
      n = n + 1L
    } else {
      at_start = false
      n = n + char_utf8_len(ch).to_int64()
    }
  }
  n
}
