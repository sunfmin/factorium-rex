///|
priv struct CmdOut {
  exit_code : Int32
  stdout : String
  stderr : String
}

///|
priv struct Meta {
  path : String
  repo : String
  name : String
  comment : String
}

///|
fn env_var(key : String) -> String {
  match @env.get_env_vars().get(key) {
    Some(v) => v
    None => ""
  }
}

///|
fn rex_bin() -> String {
  let v = env_var("FACTORIUM_REX_BIN")
  if v != "" {
    v
  } else {
    "rex"
  }
}

///|
fn git_bin() -> String {
  let v = env_var("FACTORIUM_GIT_BIN")
  if v != "" {
    v
  } else {
    "git"
  }
}

///|
async fn rex_server() -> String? {
  let from_env = env_var("FACTORIUM_REX_SERVER").trim().to_owned()
  if from_env != "" {
    return Some(from_env)
  }
  let xdg = env_var("XDG_CONFIG_HOME")
  let home = env_var("HOME")
  let cfg = if xdg != "" {
    "\{xdg}/factorium-rex/server"
  } else if home != "" {
    "\{home}/.config/factorium-rex/server"
  } else {
    return None
  }
  let exists = @fs.exists(cfg) catch { _ => false }
  if !exists {
    return None
  }
  let raw = @fs.read_text(cfg) catch { _ => return None }
  let trimmed = raw.trim().to_owned()
  if trimmed == "" {
    None
  } else {
    Some(trimmed)
  }
}

///|
fn worktrees_root() -> String {
  let override_dir = env_var("FACTORIUM_REX_WORKTREES")
  if override_dir != "" {
    return override_dir
  }
  let xdg = env_var("XDG_DATA_HOME")
  if xdg != "" {
    return "\{xdg}/factorium-rex/worktrees"
  }
  let home = env_var("HOME")
  if home != "" {
    "\{home}/.local/share/factorium-rex/worktrees"
  } else {
    "/tmp/factorium-rex/worktrees"
  }
}

///|
fn meta_dir() -> String {
  "\{worktrees_root()}/.meta"
}

///|
fn runs_dir() -> String {
  "\{worktrees_root()}/.runs"
}

///|
fn terminals_dir() -> String {
  "\{worktrees_root()}/.terminals"
}

///|
fn json_record_path(dir : String, key : String) -> String {
  "\{dir}/\{@core.sanitize_slug(key)}.json"
}

///|
async fn write_json_record(
  dir : String,
  key : String,
  json : Json,
) -> Result[Unit, String] {
  @fs.mkdir(dir, recursive=true, allow_existing=true) catch {
    err => return Err("mkdir \{dir}: \{err}")
  }
  @fs.write_text(
    json_record_path(dir, key),
    json.stringify(),
    create_mode=CreateOrTruncate,
  ) catch {
    err => return Err("write \{dir}: \{err}")
  }
  Ok(())
}

///|
async fn read_json_records(dir : String) -> Array[(String, Json?)] {
  let entries = @fs.readdir(dir) catch { _ => return [] }
  entries.sort()
  let out : Array[(String, Json?)] = []
  for name in entries {
    if !name.has_suffix(".json") {
      continue
    }
    let full = "\{dir}/\{name}"
    let raw = @fs.read_text(full) catch { _ => continue }
    let parsed : Json? = Some(@json.parse(raw)) catch { _ => None }
    out.push((full, parsed))
  }
  out
}

///|
async fn remove_terminal_record(handle : String) -> Unit {
  @fs.remove(json_record_path(terminals_dir(), handle), allow_missing=true) catch {
    _ => ()
  }
}

///|
fn run_marker_for(handle : String) -> String {
  let slug = @core.sanitize_slug(handle)
  "\{runs_dir()}/\{slug}"
}

///|
extern "c" fn current_pid() -> Int32 = "factorium_rex_getpid"

///|
extern "c" fn pid_is_alive_raw(pid : Int32) -> Int32 = "factorium_rex_pid_alive"

///|
fn pid_is_alive(pid : Int32) -> Bool {
  pid_is_alive_raw(pid) != 0
}

///|
async fn mark_run_block(handle : String) -> Result[Unit, String] {
  let dir = runs_dir()
  @fs.mkdir(dir, recursive=true, allow_existing=true) catch {
    err => return Err("mkdir \{dir}: \{err}")
  }
  let path = run_marker_for(handle)
  @fs.write_text(
    path,
    @core.format_run_marker(handle, current_pid()),
    create_mode=CreateOrTruncate,
  ) catch {
    err => return Err("write \{path}: \{err}")
  }
  Ok(())
}

///|
async fn unmark_run_block(handle : String) -> Unit {
  @fs.remove(run_marker_for(handle), allow_missing=true) catch {
    _ => ()
  }
}

///|
async fn sweep_stale_runs() -> Unit {
  let dir = runs_dir()
  let entries = @fs.readdir(dir) catch { _ => return }
  for name in entries {
    let full = "\{dir}/\{name}"
    let raw = @fs.read_text(full) catch { _ => continue }
    match @core.parse_run_marker(raw) {
      None => @fs.remove(full, allow_missing=true) catch { _ => () }
      Some({ pid: Some(pid), .. }) if pid_is_alive(pid) => ()
      Some({ handle, .. }) =>
        if close_block(handle) is Ok(_) {
          @fs.remove(full, allow_missing=true) catch {
            _ => ()
          }
        }
    }
  }
}

///|
fn json_str(v : Json?) -> String {
  match v {
    Some(String(s)) => s
    _ => ""
  }
}

///|
fn json_obj(v : Json?) -> Map[String, Json]? {
  match v {
    Some(Object(m)) => Some(m)
    _ => None
  }
}

///|
async fn run_cmd(
  bin : String,
  args : Array[String],
  stdin_text? : String,
) -> Result[CmdOut, String] {
  let mut out : CmdOut = { exit_code: 0, stdout: "", stderr: "", }
  @async.with_task_group(group => {
    let stdin : @process.ProcessInput = match stdin_text {
      None => Empty
      Some(input) => {
        let (r, w) = @process.write_to_process()
        group.add_defer(() => r.close())
        group.spawn_bg(async fn() {
          defer w.close()
          w.text.write_string(input) catch {
            _ => ()
          }
        })
        Shared(r)
      }
    }
    let ran = @process.run(bin, args, stdin~, stdout=Collect, stderr=Collect, accepted_exit_code=_ => {
      true
    })
    let stdout = ran.stdout_text() catch { _ => "" }
    let stderr = ran.stderr_text() catch { _ => "" }
    out = { exit_code: ran.exit_code, stdout, stderr, }
  }) catch {
    err => return Err("\{bin}: \{err}")
  }
  Ok(out)
}

///|
async fn run_rex(
  args : Array[String],
  stdin_text? : String,
) -> Result[CmdOut, String] {
  let full : Array[String] = []
  match rex_server() {
    Some(server) => {
      full.push("-S")
      full.push(server)
    }
    None => ()
  }
  for a in args {
    full.push(a)
  }
  run_cmd(rex_bin(), full, stdin_text?)
}

///|
async fn rex_json(args : Array[String]) -> Result[Json, String] {
  let out = match run_rex(args) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  if out.exit_code != 0 {
    let msg = out.stderr.trim().to_owned()
    let detail = if msg != "" { msg } else { out.stdout.trim().to_owned() }
    return Err("rex \{args.join(" ")}: \{detail}")
  }
  let parsed = @json.parse(out.stdout) catch {
    err => return Err("rex returned invalid JSON: \{err}")
  }
  Ok(parsed)
}

///|
fn meta_to_json(m : Meta) -> Json {
  {
    "path": ToJson::to_json(m.path),
    "repo": ToJson::to_json(m.repo),
    "name": ToJson::to_json(m.name),
    "comment": ToJson::to_json(m.comment),
  }
}

///|
fn meta_from_json(json : Json) -> Meta? {
  guard json is Object(obj) else { return None }
  let path = json_str(obj.get("path"))
  if path == "" {
    return None
  }
  Some({
    path,
    repo: json_str(obj.get("repo")),
    name: json_str(obj.get("name")),
    comment: json_str(obj.get("comment")),
  })
}

///|
async fn write_meta(m : Meta) -> Result[Unit, String] {
  write_json_record(meta_dir(), m.path, meta_to_json(m))
}

///|
async fn read_all_meta() -> Array[(String, Meta)] {
  let out : Array[(String, Meta)] = []
  for pair in read_json_records(meta_dir()) {
    if pair.1 is Some(json) && meta_from_json(json) is Some(m) {
      out.push((pair.0, m))
    }
  }
  out
}

///|
async fn handle_doctor() -> @core.Answer {
  let findings : Array[@core.Finding] = []
  let git = git_bin()
  match run_cmd(git, ["--version"]) {
    Err(e) =>
      findings.push({
        finding: "`\{git}` could not be run: \{e}",
        fix: "install git and ensure it is on PATH",
      })
    Ok(o) if o.exit_code != 0 =>
      findings.push({
        finding: "`\{git} --version` exited \{o.exit_code}",
        fix: "verify your git installation",
      })
    Ok(_) => ()
  }
  let rex = rex_bin()
  match run_cmd(rex, ["version"]) {
    Err(e) =>
      findings.push({
        finding: "`\{rex}` could not be run: \{e}",
        fix: "install Rex CLI and ensure `rex` is on PATH",
      })
    Ok(o) if o.exit_code != 0 =>
      findings.push({
        finding: "`\{rex} version` exited \{o.exit_code}",
        fix: "verify your Rex installation",
      })
    Ok(_) =>
      match rex_json(["whoami", "--json"]) {
        Ok(_) => ()
        Err(e) =>
          findings.push({
            finding: "Rex server is unreachable: \{e}",
            fix: "start Rex server (`rex server start`) or check `FACTORIUM_REX_SERVER`",
          })
      }
  }
  @core.Answer::Doctor(findings=FixedArray::from_array(findings))
}

///|
async fn handle_worktree_create(
  repo : String,
  name : String,
  branch : String,
  rev : String,
  comment : String,
) -> @core.Answer {
  let checkout = @core.sanitize_slug(@core.basename(repo))
  let slug = @core.sanitize_slug(name)
  let parent = "\{worktrees_root()}/\{checkout}"
  let wt_path = "\{parent}/\{slug}"
  @fs.mkdir(parent, recursive=true, allow_existing=true) catch {
    err => return @core.Answer::backend("mkdir \{parent}: \{err}")
  }
  // git refuses to add over the record of a worktree gone from disk.
  let exists = @fs.exists(wt_path) catch { _ => true }
  if !exists {
    let _ = git_worktree_remove(repo, wt_path)
  }
  let ran = match
    run_cmd(git_bin(), [
      "-C", repo, "worktree", "add", "-B", branch, wt_path, rev,
    ]) {
    Ok(o) => o
    Err(e) => return @core.Answer::backend(e)
  }
  if ran.exit_code != 0 {
    return @core.Answer::backend(
      "git worktree add failed: \{ran.stderr.trim().to_owned()}",
    )
  }
  // Kept absolute: `remove` may run from another directory.
  let repo = git_common_dir(repo).unwrap_or(repo)
  match write_meta({ path: wt_path, repo, name, comment, }) {
    Ok(_) => ()
    Err(e) => return @core.Answer::backend(e)
  }
  @core.Answer::WorktreeCreated(path=wt_path)
}

///|
/// Leaves out a worktree missing from disk but keeps its meta record: it alone
/// names the repo whose git record `worktree remove` clears.
async fn handle_worktree_list() -> @core.Answer {
  let out : Array[@core.WorktreeEntry] = []
  for pair in read_json_records(meta_dir()) {
    if pair.1 is Some(json) && meta_from_json(json) is Some(m) {
      let exists = @fs.exists(m.path) catch { _ => false }
      if exists {
        out.push({ path: m.path, name: m.name, comment: m.comment, })
      }
    } else {
      @fs.remove(pair.0, allow_missing=true) catch {
        _ => ()
      }
    }
  }
  @core.Answer::Worktrees(worktrees=FixedArray::from_array(out))
}

///|
async fn handle_worktree_set(
  path : String,
  name : String?,
  comment : String?,
) -> @core.Answer {
  if name is None && comment is None {
    return @core.Answer::usage(
      "worktree set requires at least one of --name or --comment",
    )
  }
  let metas = read_all_meta()
  let mut existing : Meta = { path, repo: "", name: "", comment: "", }
  for pair in metas {
    if pair.1.path == path {
      existing = pair.1
      break
    }
  }
  let updated : Meta = {
    path,
    repo: existing.repo,
    name: name.unwrap_or(existing.name),
    comment: comment.unwrap_or(existing.comment),
  }
  match write_meta(updated) {
    Ok(_) => @core.Answer::Ok
    Err(e) => @core.Answer::backend(e)
  }
}

///|
async fn live_factorium_block_ids() -> Result[Map[String, Bool], String] {
  let sid = match find_session(@core.factorium_session) {
    Ok(Some(id)) => id
    Ok(None) => return Ok(Map([]))
    Err(e) => return Err(e)
  }
  match rex_json(["session", "inspect", sid, "--json"]) {
    Ok(inspected) => Ok(@core.session_block_ids(inspected))
    Err(e) if @core.is_not_found_error(e) => Ok(Map([]))
    Err(e) => Err(e)
  }
}

///|
async fn list_factorium_terminals() -> Result[
  Array[@core.TerminalEntry],
  String,
] {
  let records : Array[(String, @core.TerminalEntry)] = []
  for pair in read_json_records(terminals_dir()) {
    let parsed : @core.TerminalEntry? = match pair.1 {
      Some(json) => Some(@json.from_json(json)) catch { _ => None }
      None => None
    }
    match parsed {
      Some(entry) if entry.handle != "" => records.push((pair.0, entry))
      _ => @fs.remove(pair.0, allow_missing=true) catch { _ => () }
    }
  }
  if records.is_empty() {
    return Ok([])
  }
  let live = match live_factorium_block_ids() {
    Ok(ids) => ids
    Err(e) => return Err(e)
  }
  let out : Array[@core.TerminalEntry] = []
  for pair in records {
    if live.contains(pair.1.handle) {
      out.push(pair.1)
    } else {
      @fs.remove(pair.0, allow_missing=true) catch {
        _ => ()
      }
    }
  }
  Ok(out)
}

///|
async fn block_cwd(handle : String) -> String? {
  let proc_json = match
    rex_json(["block", "call", "-s", handle, "-b", handle, "process", "{}"]) {
    Ok(v) => v
    Err(_) => return None
  }
  guard json_obj(Some(proc_json)) is Some(m) else { return None }
  match json_obj(m.get("child")) {
    Some(c) => {
      let cwd = json_str(c.get("cwd"))
      if cwd != "" {
        return Some(cwd)
      }
    }
    None => ()
  }
  match json_obj(m.get("foreground")) {
    Some(f) => {
      let cwd = json_str(f.get("cwd"))
      if cwd != "" {
        return Some(cwd)
      }
    }
    None => ()
  }
  None
}

///|
async fn clear_worktree_terminals(path : String) -> Result[Unit, String] {
  let terms = match list_factorium_terminals() {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  let prefix = if path.has_suffix("/") { path } else { "\{path}/" }
  let mut first_err : String? = None
  for t in terms {
    match block_cwd(t.handle) {
      Some(cwd) if cwd == path || cwd.has_prefix(prefix) =>
        match close_block(t.handle) {
          Ok(_) => remove_terminal_record(t.handle)
          Err(e) => if first_err is None { first_err = Some(e) }
        }
      _ => ()
    }
  }
  match first_err {
    Some(e) => Err(e)
    None => Ok(())
  }
}

///|
/// The files `git status --porcelain` names in the worktree at `path`; none
/// when the path is gone, so a remove that finishes a removal goes on.
async fn uncommitted(path : String) -> Result[Array[String], String] {
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return Ok([])
  }
  match run_cmd(git_bin(), ["-C", path, "status", "--porcelain"]) {
    Ok(o) if o.exit_code == 0 =>
      Ok(
        o.stdout
        .split("\n")
        .filter(line => line.length() > 3)
        .map(line => line[3:].to_owned())
        .collect(),
      )
    Ok(o) =>
      Err(
        "git status \{path} exited \{o.exit_code}: \{o.stderr.trim()}; pass `--force` to remove it unread",
      )
    Err(e) => Err(e)
  }
}

///|
/// Whether git removed the worktree at `path` and its record; where the
/// directory is already gone, the record alone. Never `git worktree prune`:
/// it drops the record of every worktree of `repo` missing from disk.
async fn git_worktree_remove(repo : String, path : String) -> Bool {
  repo != "" &&
  run_cmd(git_bin(), ["-C", repo, "worktree", "remove", "--force", path])
  is Ok(o) &&
  o.exit_code == 0
}

///|
/// The absolute git directory of the repo `dir` belongs to, shared by all
/// its worktrees: from it git can drop the record of any of them.
async fn git_common_dir(dir : String) -> String? {
  match
    run_cmd(git_bin(), [
      "-C", dir, "rev-parse", "--path-format=absolute", "--git-common-dir",
    ]) {
    Ok(o) if o.exit_code == 0 && o.stdout.trim() != "" =>
      Some(o.stdout.trim().to_owned())
    _ => None
  }
}

///|
async fn handle_worktree_remove(path : String, force~ : Bool) -> @core.Answer {
  // git and the meta record name it with no trailing slash.
  let path = match path.trim_end(chars="/") {
    "" => path
    trimmed => trimmed.to_owned()
  }
  if !force {
    match uncommitted(path) {
      Ok([]) => ()
      Ok(files) => return @core.Answer::dirty(path, files)
      Err(e) => return @core.Answer::backend(e)
    }
  }
  let _ = clear_worktree_terminals(path)
  let metas = read_all_meta()
  let mut repo = ""
  let mut meta_file = ""
  for pair in metas {
    if pair.1.path == path {
      meta_file = pair.0
      repo = pair.1.repo
      break
    }
  }
  // The record's repo may be relative to where `create` ran; while the
  // worktree is on disk, git itself names its repo too.
  let repos = [repo]
  if git_common_dir(path) is Some(common) && common != repo {
    repos.push(common)
  }
  // Each repo is tried: one that is not the worktree's refuses harmlessly.
  for r in repos {
    let _ = git_worktree_remove(r, path)
  }
  // Still on disk: git removed nothing.
  let exists = @fs.exists(path) catch { _ => false }
  if exists {
    @fs.remove(path, recursive=true, allow_missing=true) catch {
      err => return @core.Answer::backend("remove \{path}: \{err}")
    }
    for r in repos {
      let _ = git_worktree_remove(r, path)
    }
  }
  if meta_file != "" {
    @fs.remove(meta_file, allow_missing=true) catch {
      _ => ()
    }
  }
  @core.Answer::Ok
}

///|
async fn find_session(label : String) -> Result[String?, String] {
  let listed = match rex_json(["ls", "--json"]) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if json_obj(Some(listed)) is Some(root) &&
    root.get("sessions") is Some(Array(sessions)) {
    for s in sessions {
      if json_obj(Some(s)) is Some(sm) && json_str(sm.get("label")) == label {
        let sid = json_str(sm.get("session_id"))
        if sid != "" {
          return Ok(Some(sid))
        }
      }
    }
  }
  Ok(None)
}

///|
async fn ensure_session(label : String) -> Result[String, String] {
  match find_session(label) {
    Ok(Some(sid)) => return Ok(sid)
    Ok(None) => ()
    Err(e) => return Err(e)
  }
  let payload : Json = { "label": ToJson::to_json(label) }
  let created = match
    rex_json(["api", "call", "session.create", payload.stringify()]) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let sid = match json_obj(Some(created)) {
    Some(m) => json_str(m.get("session_id"))
    None => ""
  }
  if sid == "" {
    Err("rex session.create returned no session_id")
  } else {
    Ok(sid)
  }
}

///|
fn extract_block_id(made : Json) -> String {
  match json_obj(Some(made)) {
    Some(m) => {
      let direct = json_str(m.get("block_id"))
      if direct != "" {
        direct
      } else {
        let focused = json_str(m.get("focused_block_id"))
        if focused != "" {
          focused
        } else {
          match m.get("block_ids") {
            Some(Array([String(first), ..])) => first
            _ => ""
          }
        }
      }
    }
    None => ""
  }
}

///|
async fn close_block(handle : String) -> Result[Unit, String] {
  match run_rex(["block", "close", "-s", handle, handle]) {
    Ok(o) if o.exit_code == 0 || @core.is_not_found_error(o.stderr) => Ok(())
    Ok(o) => Err("rex block close: \{o.stderr.trim().to_owned()}")
    Err(e) => Err(e)
  }
}

///|
async fn open_block(
  dir : String,
  title : String,
  group : String?,
  keep_open : Bool,
  cmd_args : Array[String],
) -> Result[String, String] {
  let window_label = @core.window_label_for_group(group)
  for attempt in 0..<2 {
    let sid = match ensure_session(@core.factorium_session) {
      Ok(id) => id
      Err(e) => return Err(e)
    }
    let plan = match rex_json(["session", "inspect", sid, "--json"]) {
      Ok(inspected) => @core.plan_window_split(inspected, window_label)
      Err(e) if attempt == 0 && @core.is_not_found_error(e) => continue
      Err(e) => return Err(e)
    }
    let (args, is_new_window) = match plan {
      Some({ anchor, direction, }) =>
        (
          [
            "split",
            "-s",
            sid,
            "-b",
            anchor,
            "--split=\{direction}",
            "--label=\{title}",
          ],
          false,
        )
      None => (["window", "new", "-s", sid, window_label], true)
    }
    args.push("-c")
    args.push(dir)
    args.push("--focus=false")
    if keep_open {
      args.push("--keep-open")
    }
    args.push("--json")
    args.push("--")
    for a in cmd_args {
      args.push(a)
    }
    match rex_json(args) {
      Ok(made) => {
        let handle = extract_block_id(made)
        if handle == "" {
          return Err("rex \{args[0]} returned no block_id: \{made.stringify()}")
        }
        if is_new_window {
          let _ = run_rex(["block", "rename", "-s", sid, "--", handle, title])
        }
        return Ok(handle)
      }
      Err(e) if attempt == 0 && @core.is_not_found_error(e) => continue
      Err(e) => return Err(e)
    }
  }
  Err("rex open block failed")
}

///|
async fn handle_terminal_open(
  dir : String,
  title : String,
  command : String,
  group : String?,
) -> @core.Answer {
  match open_block(dir, title, group, false, ["/bin/sh", "-c", command]) {
    Ok(handle) =>
      match
        write_json_record(
          terminals_dir(),
          handle,
          ToJson::to_json(@core.TerminalEntry::{ handle, title, }),
        ) {
        Ok(_) => @core.Answer::TerminalOpened(handle~)
        Err(e) => @core.Answer::backend(e)
      }
    Err(e) => @core.Answer::backend(e)
  }
}

///|
async fn capture_run_output(handle : String) -> String {
  capture_screen(handle).unwrap_or("")
}

///|
async fn handle_terminal_run(
  dir : String,
  title : String,
  command : String,
  group : String?,
  timeout : Int32?,
) -> @core.Answer {
  sweep_stale_runs()
  let handle = match
    open_block(dir, title, group, true, [
      "/bin/sh",
      "-c",
      @core.run_shell_wrapper(),
      "_",
      command,
    ]) {
    Ok(h) => h
    Err(e) => return @core.Answer::backend(e)
  }
  let outcome : (@core.Answer, Bool)? = @async.handle_cancellation(async fn() {
    match mark_run_block(handle) {
      Ok(_) => ()
      Err(e) => return (@core.Answer::backend(e), true)
    }
    let deadline : Int64? = timeout.map(s => @async.now() + s.to_int64() * 1000L)
    for ;; {
      match query_process_state(handle) {
        Ok(Some(Exited(exit_code~))) => {
          let output = capture_run_output(handle)
          return (
            @core.Answer::TerminalRan(exit_code~, timed_out=false, output~),
            true,
          )
        }
        Ok(Some(Running)) => ()
        Ok(None) =>
          return (
            @core.Answer::TerminalRan(
              exit_code=None,
              timed_out=false,
              output="",
            ),
            false,
          )
        Err(e) => return (@core.Answer::backend(e), true)
      }
      match deadline {
        Some(dl) => {
          let rem = dl - @async.now()
          if rem <= 0L {
            let output = capture_run_output(handle)
            return (
              @core.Answer::TerminalRan(exit_code=None, timed_out=true, output~),
              true,
            )
          }
          @async.sleep(if rem < 200L { rem.to_int() } else { 200 })
        }
        None => @async.sleep(200)
      }
    }
  })
  let (answer, needs_close) = outcome.unwrap_or(
    (
      @core.Answer::TerminalRan(exit_code=None, timed_out=false, output=""),
      true,
    ),
  )
  @async.protect_from_cancel(async fn() {
    let closed = if needs_close { close_block(handle) } else { Ok(()) }
    if closed is Ok(_) {
      unmark_run_block(handle)
    }
  })
  answer
}

///|
async fn handle_terminal_list() -> @core.Answer {
  sweep_stale_runs()
  match list_factorium_terminals() {
    Ok(terms) =>
      @core.Answer::Terminals(terminals=FixedArray::from_array(terms))
    Err(e) => @core.Answer::backend(e)
  }
}

///|
async fn query_program_status(handle : String) -> String? {
  match
    rex_json([
      "block", "call", "-s", handle, "-b", handle, "program_status", "{}",
    ]) {
    Ok(v) => @core.program_status_state(v)
    Err(_) => None
  }
}

///|
async fn query_process_state(
  handle : String,
) -> Result[@core.ProcessState?, String] {
  match
    rex_json(["block", "call", "-s", handle, "-b", handle, "process", "{}"]) {
    Ok(v) => Ok(Some(@core.process_state(v)))
    Err(e) if @core.is_not_found_error(e) => Ok(None)
    Err(e) => Err(e)
  }
}

///|
async fn is_process_running(handle : String) -> Result[Bool, String] {
  match query_process_state(handle) {
    Ok(Some(Running)) => Ok(true)
    Ok(_) => Ok(false)
    Err(e) => Err(e)
  }
}

///|
let format_max_bytes : Int32 = 983040

///|
fn json_nonneg_int64(v : Json?) -> Int64? {
  match v {
    Some(Number(n, ..)) if n >= 0.0 &&
      n <= 9007199254740991.0 &&
      n.to_int64().to_double() == n => Some(n.to_int64())
    _ => None
  }
}

///|
async fn read_blob_from(
  handle : String,
  blob_id : Int64,
  start : Int64,
) -> Result[String, String] {
  let out = StringBuilder()
  let mut offset = start
  let mut first = true
  for ;; {
    let payload = "{\"id\":\{blob_id},\"offset\":\{offset},\"max_bytes\":\{format_max_bytes}}"
    let reply = match
      rex_json([
        "block", "call", "-s", handle, "-b", handle, "blob_read", payload,
      ]) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    guard json_obj(Some(reply)) is Some(m) &&
      m.get("data") is Some(String(data)) else {
      return Err("rex blob_read returned invalid reply")
    }
    out.write_string(data)
    if m.get("eof") is Some(True) || data == "" {
      break
    }
    offset = offset + @core.utf8_byte_len(data, unaligned=first && start > 0L)
    first = false
  }
  Ok(out.to_string())
}

///|
async fn capture_screen(
  handle : String,
  tail_lines? : Int32,
) -> Result[String, String] {
  let payload = "{\"format\":\"text\",\"trim\":true,\"max_bytes\":\{format_max_bytes}}"
  let formatted = match
    rex_json(["block", "call", "-s", handle, "-b", handle, "format", payload]) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  guard json_obj(Some(formatted)) is Some(m) else {
    return Err("rex format returned non-object")
  }
  let content = json_str(m.get("content"))
  guard !(m.get("eof") is Some(True)) &&
    json_nonneg_int64(m.get("id")) is Some(blob_id) else {
    return Ok(content)
  }
  let head_bytes = @core.utf8_byte_len(content)
  if tail_lines is Some(min_lines) &&
    json_nonneg_int64(m.get("total")) is Some(total) &&
    total > head_bytes {
    let needed = if min_lines <= 0 { 1 } else { min_lines }
    let est = needed.to_int64() * 512L
    let mut window = if est > 131072L { est } else { 131072L }
    while total > window && total - window > head_bytes {
      let tail = match read_blob_from(handle, blob_id, total - window) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      if tail.find("\n") is Some(i) {
        let cleaned = tail[i + 1:].to_owned()
        if cleaned != "" && @core.tail_lines(cleaned, needed).length() >= needed {
          return Ok(cleaned)
        }
      }
      window = window * 2L
    }
  }
  read_blob_from(handle, blob_id, head_bytes).map(rest => content + rest)
}

///|
async fn handle_terminal_screen(handle : String, lines : Int32) -> @core.Answer {
  match is_process_running(handle) {
    Ok(false) => return @core.Answer::ScreenExited
    Err(e) => return @core.Answer::backend(e)
    Ok(true) => ()
  }
  match capture_screen(handle, tail_lines=lines) {
    Ok(content) =>
      @core.Answer::ScreenRunning(lines=@core.tail_lines(content, lines))
    Err(e) if @core.is_not_found_error(e) => @core.Answer::ScreenExited
    Err(e) => @core.Answer::backend(e)
  }
}

///|
async fn handle_terminal_ready(
  handle : String,
  timeout : Int32,
) -> @core.Answer {
  let deadline = @async.now() + timeout.to_int64() * 1000L
  let mut prev : String? = None
  while @async.now() < deadline {
    match is_process_running(handle) {
      Ok(false) => return @core.Answer::backend("terminal exited while waiting")
      Err(e) => return @core.Answer::backend(e)
      Ok(true) => ()
    }
    match query_program_status(handle) {
      Some("idle" | "done" | "blocked" | "error") => return @core.Answer::Ok
      _ => ()
    }
    match capture_screen(handle, tail_lines=@core.default_screen_lines) {
      Ok(content) => {
        let trimmed = content.trim().to_owned()
        if trimmed != "" && prev == Some(trimmed) {
          return @core.Answer::Ok
        }
        prev = Some(trimmed)
      }
      Err(_) => ()
    }
    @async.sleep(500)
  }
  @core.Answer::backend("terminal ready timed out after \{timeout}s")
}

///|
async fn rex_ok(
  args : Array[String],
  label : String,
  stdin_text? : String,
) -> Result[Unit, String] {
  match run_rex(args, stdin_text?) {
    Ok(o) if o.exit_code == 0 => Ok(())
    Ok(o) => Err("\{label}: \{o.stderr.trim().to_owned()}")
    Err(e) => Err(e)
  }
}

///|
async fn send_raw(handle : String, text : String) -> Result[Unit, String] {
  rex_ok(["send", "-s", handle, "-b", handle, text], "rex send")
}

///|
async fn send_text_and_enter(
  handle : String,
  text : String,
) -> Result[Unit, String] {
  let bracketed = match
    rex_json(["block", "call", "-s", handle, "-b", handle, "modes", "{}"]) {
    Ok(v) => @core.bracketed_paste_enabled(v)
    Err(_) => false
  }
  for chunk in @core.prepare_send_chunks(text, bracketed~) {
    match
      rex_ok(["send", "-s", handle, "-b", handle], "rex send", stdin_text=chunk) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  @async.sleep(80)
  rex_ok(
    ["send-key", "-s", handle, "-b", handle, "enter"],
    "rex send-key enter",
  )
}

///|
async fn settle_brief(handle : String, max_ms : Int32) -> Unit {
  let deadline = @async.now() + max_ms.to_int64()
  while @async.now() < deadline {
    if query_program_status(handle) == Some("idle") {
      return
    }
    @async.sleep(250)
  }
}

///|
async fn handle_terminal_deliver(
  handle : String,
  text : String,
  interrupt : String?,
) -> @core.Answer {
  if interrupt is Some(key) {
    match send_raw(handle, key) {
      Ok(_) => ()
      Err(e) => return @core.Answer::backend(e)
    }
    settle_brief(handle, 1000)
  }
  match send_text_and_enter(handle, text) {
    Ok(_) => ()
    Err(e) => return @core.Answer::backend(e)
  }
  // Fast path: if the program reports OSC 7501 `working`, return submitted.
  let deadline = @async.now() + 1000L
  while @async.now() < deadline {
    if query_program_status(handle) == Some("working") {
      return @core.Answer::Delivered(delivery="submitted")
    }
    @async.sleep(200)
  }
  // Fallback: factorium's outbox verifies via the harness's session file.
  @core.Answer::Delivered(delivery="queued")
}

///|
/// Answers every command: the one function the binary carries a `Request` to.
pub async fn handle(request : @core.Request) -> @core.Answer {
  match request {
    Doctor => handle_doctor()
    WorktreeCreate(repo~, name~, branch~, rev~, comment~) =>
      handle_worktree_create(repo, name, branch, rev, comment)
    WorktreeList => handle_worktree_list()
    WorktreeSet(path~, name~, comment~) =>
      handle_worktree_set(path, name, comment)
    WorktreeRemove(path~, force~) => handle_worktree_remove(path, force~)
    WorktreeClear(path~) =>
      match clear_worktree_terminals(path) {
        Ok(_) => @core.Answer::Ok
        Err(e) => @core.Answer::backend(e)
      }
    TerminalOpen(dir~, title~, command~, group~) =>
      handle_terminal_open(dir, title, command, group)
    TerminalRun(dir~, title~, command~, group~, timeout~) =>
      handle_terminal_run(dir, title, command, group, timeout)
    TerminalReady(handle~, timeout~) => handle_terminal_ready(handle, timeout)
    TerminalSend(handle~, text~) =>
      match send_text_and_enter(handle, text) {
        Ok(_) => @core.Answer::Ok
        Err(e) => @core.Answer::backend(e)
      }
    TerminalPress(handle~, key~) =>
      match send_raw(handle, key) {
        Err(e) => @core.Answer::backend(e)
        Ok(_) => {
          settle_brief(handle, 1500)
          @core.Answer::Ok
        }
      }
    TerminalDeliver(handle~, text~, interrupt~) =>
      handle_terminal_deliver(handle, text, interrupt)
    TerminalScreen(handle~, lines~) => handle_terminal_screen(handle, lines)
    TerminalList => handle_terminal_list()
    TerminalClose(handle~) =>
      match close_block(handle) {
        Ok(_) => {
          remove_terminal_record(handle)
          @core.Answer::Ok
        }
        Err(e) => @core.Answer::backend(e)
      }
  }
}
