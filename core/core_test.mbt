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
