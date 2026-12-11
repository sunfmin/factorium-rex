///|
test "exit codes and helpers" {
  assert_eq(@core.Answer::Ok.exit_code().get(), 0)
  assert_eq(@core.Answer::usage("bad").exit_code().get(), 2)
  assert_eq(@core.Answer::backend("boom").exit_code().get(), 1)
  assert_eq(@core.sanitize_slug("web#42 / landing"), "web-42-landing")
  assert_eq(@core.basename("/Users/me/src/web/"), "web")
  assert_eq(@core.tail_lines("a\nb\nc\n", 2), ["b", "c"])
  assert_true(@core.is_factorium_session("factorium"))
  assert_true(@core.is_factorium_session("factorium:web"))
  assert_false(@core.is_factorium_session("Onboarding"))
}

///|
test "program_status_state reads root OSC 7501 state" {
  let empty : Json = { "records": [] }
  assert_eq(@core.program_status_state(empty), None)
  let working : Json = {
    "records": [{ "state": "working", "updated_at": "2026-12-11T00:00:00Z" }],
  }
  assert_eq(@core.program_status_state(working), Some("working"))
  let nested : Json = {
    "records": [
      { "id": "sub", "state": "blocked", "updated_at": "2026-12-11T00:00:00Z" },
      { "state": "idle", "updated_at": "2026-12-11T00:00:00Z" },
    ],
  }
  assert_eq(@core.program_status_state(nested), Some("idle"))
}

///|
test "process_state parses running, normal exit, and signal exit" {
  let running : Json = { "last_exit": Json::null() }
  assert_eq(@core.process_state(running), @core.ProcessState::Running)
  let missing : Json = Json::empty_object()
  assert_eq(@core.process_state(missing), @core.ProcessState::Running)
  let ok : Json = { "last_exit": { "exit_code": 0 } }
  assert_eq(
    @core.process_state(ok),
    @core.ProcessState::Exited(exit_code=Some(0)),
  )
  let ctrl_c : Json = {
    "last_exit": { "exit_code": 130, "error": "exit status 130" },
  }
  assert_eq(
    @core.process_state(ctrl_c),
    @core.ProcessState::Exited(exit_code=Some(130)),
  )
  let signaled : Json = {
    "last_exit": { "exit_code": -1, "error": "signal: interrupt" },
  }
  assert_eq(
    @core.process_state(signaled),
    @core.ProcessState::Exited(exit_code=None),
  )
}

///|
test "filter_worker_terminals excludes transient run blocks" {
  let terms : Array[@core.TerminalEntry] = [
    { handle: "block:worker", title: "web#1", },
    { handle: "block:run-1", title: "landing web#1", },
    { handle: "block:worker-2", title: "web#2", },
  ]
  assert_eq(@core.filter_worker_terminals(terms, ["block:run-1"]), [
    { handle: "block:worker", title: "web#1", },
    { handle: "block:worker-2", title: "web#2", },
  ])
}

///|
test "is_not_found_error and run_shell_wrapper" {
  assert_true(@core.is_not_found_error("Error: block not_found"))
  assert_true(@core.is_not_found_error("Session Not Found"))
  assert_true(@core.is_not_found_error("unknown block id"))
  assert_false(@core.is_not_found_error("connection refused"))
  let wrapper = @core.run_shell_wrapper()
  assert_true(wrapper.contains("7501;state=working:app=factorium"))
  assert_true(wrapper.contains("exec /bin/sh -c \"$1\""))
}

///|
test "TerminalRan answer round-trips JSON and exits 0" {
  let ok = @core.Answer::TerminalRan(
    exit_code=Some(0),
    timed_out=false,
    output="ok\n",
  )
  assert_eq(ok.exit_code().get(), 0)
  let ok_json = ToJson::to_json(ok)
  assert_eq(ok_json, { "exit_code": 0, "timed_out": false, "output": "ok\n" })
  assert_eq(@json.from_json(ok_json), ok)

  let timed = @core.Answer::TerminalRan(
    exit_code=None,
    timed_out=true,
    output="partial\n",
  )
  assert_eq(timed.exit_code().get(), 0)
  let timed_json = ToJson::to_json(timed)
  assert_eq(timed_json, {
    "exit_code": Json::null(),
    "timed_out": true,
    "output": "partial\n",
  })
  assert_eq(@json.from_json(timed_json), timed)
}
