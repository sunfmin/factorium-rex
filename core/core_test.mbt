///|
test "exit codes and helpers" {
  assert_eq(@core.Answer::Ok.exit_code().get(), 0)
  assert_eq(@core.Answer::usage("bad").exit_code().get(), 2)
  assert_eq(@core.Answer::backend("boom").exit_code().get(), 1)
  let dirty = @core.Answer::dirty("/tmp/wt", ["a.txt", "b.txt"])
  assert_eq(dirty.exit_code().get(), 3)
  assert_eq(
    ToJson::to_json(dirty),
    Json::object({
      "error": Json::string("/tmp/wt has uncommitted changes: a.txt, b.txt"),
      "faults": Json::array([
        Json::object({
          "code": Json::string("dirty"),
          "message": Json::string(
            "/tmp/wt has uncommitted changes: a.txt, b.txt",
          ),
          "fix": Json::string(
            "commit or move them, then remove it again; or run `factorium-rex worktree remove --path /tmp/wt --force` to discard them",
          ),
        }),
      ]),
    }),
  )
  assert_eq(@core.parse_positive("", 42), Some(42))
  assert_eq(@core.parse_positive("1", 42), Some(1))
  assert_eq(@core.parse_positive("2147483647", 42), Some(2147483647))
  assert_eq(@core.parse_positive("2147483648", 42), None)
  assert_eq(@core.parse_positive("0", 42), None)
  assert_eq(@core.parse_positive("-1", 42), None)
  assert_eq(@core.parse_positive("12a", 42), None)
  assert_eq(@core.sanitize_slug("web#42 / landing"), "web-42-landing")
  assert_eq(@core.basename("/Users/me/src/web/"), "web")
  assert_eq(@core.tail_lines("a\nb\nc\n", 2), ["b", "c"])
  assert_eq(@core.window_label_for_group(None), "watch")
  assert_eq(@core.window_label_for_group(Some("")), "watch")
  assert_eq(@core.window_label_for_group(Some("factorium")), "watch")
  assert_eq(@core.window_label_for_group(Some("factorium:")), "watch")
  assert_eq(@core.window_label_for_group(Some("factorium:web")), "web")
  assert_eq(
    @core.window_label_for_group(Some("factorium:factorium")),
    "factorium",
  )
  assert_eq(@core.window_label_for_group(Some("custom")), "custom")
}

///|
test "plan_window_split, session_block_ids, and run marker codec" {
  // Missing windows key and missing window label return None.
  assert_eq(@core.plan_window_split(Json::empty_object(), "a"), None)
  assert_eq(@core.plan_window_split({ "windows": [] }, "a"), None)
  // Single block -> split right on that block.
  let one : Json = {
    "windows": [
      {
        "label": "a",
        "layers": [
          {
            "kind": "tiled",
            "layout": { "rect": [0, 0, 1, 1], "block_id": "b1" },
          },
        ],
      },
    ],
  }
  assert_eq(
    @core.plan_window_split(one, "a"),
    Some({ anchor: "b1", direction: "right", }),
  )
  // Three blocks where b2 is largest (0.5) and h=1, v=1 -> split b2 right.
  let three : Json = {
    "windows": [
      {
        "label": "a",
        "layers": [
          {
            "kind": "tiled",
            "layout": {
              "rect": [0, 0, 1, 1],
              "split": {
                "direction": "horizontal",
                "ratio": 0.5,
                "before": {
                  "rect": [0, 0, 0.5, 1],
                  "split": {
                    "direction": "vertical",
                    "ratio": 0.5,
                    "before": { "rect": [0, 0, 0.5, 0.5], "block_id": "b1" },
                    "after": { "rect": [0, 0.5, 0.5, 0.5], "block_id": "b3" },
                  },
                },
                "after": { "rect": [0.5, 0, 0.5, 1], "block_id": "b2" },
              },
            },
            "blocks": [
              { "block_id": "b1" },
              { "block_id": "b2" },
              { "block_id": "b3" },
            ],
          },
        ],
      },
    ],
  }
  assert_eq(
    @core.plan_window_split(three, "a"),
    Some({ anchor: "b2", direction: "right", }),
  )
  // Two horizontal panes (balance=+1 > 0) split "below"; skips non-matching window.
  let two_horiz : Json = {
    "windows": [
      { "label": "other", "focused_block_id": "b0" },
      {
        "label": "a",
        "layers": [
          {
            "kind": "tiled",
            "layout": {
              "rect": [0, 0, 1, 1],
              "split": {
                "direction": "horizontal",
                "before": { "block_id": "b_norect" },
                "after": { "rect": [0.5, 0, 0.5, 1], "block_id": "b2" },
              },
            },
          },
        ],
      },
    ],
  }
  assert_eq(
    @core.plan_window_split(two_horiz, "a"),
    Some({ anchor: "b2", direction: "below", }),
  )
  // Unknown split direction contributes 0 balance, so next split goes "right".
  let unknown_dir : Json = {
    "windows": [
      {
        "label": "a",
        "layers": [
          {
            "kind": "tiled",
            "layout": {
              "split": {
                "direction": "diagonal",
                "before": { "rect": [0, 0, 0.4, 1], "block_id": "b1" },
                "after": { "rect": [0.4, 0, 0.6, 1], "block_id": "b2" },
              },
            },
          },
        ],
      },
    ],
  }
  assert_eq(
    @core.plan_window_split(unknown_dir, "a"),
    Some({ anchor: "b2", direction: "right", }),
  )
  let ids = @core.session_block_ids(three)
  assert_eq(ids.length(), 3)
  assert_true(ids.contains("b1") && ids.contains("b2") && ids.contains("b3"))
  // Window with only focused_block_id falls back cleanly; empty window returns None.
  assert_eq(
    @core.plan_window_split(
      { "windows": [{ "label": "w", "focused_block_id": "b9" }] },
      "w",
    ),
    Some({ anchor: "b9", direction: "right", }),
  )
  assert_eq(
    @core.plan_window_split({ "windows": [{ "label": "empty" }] }, "empty"),
    None,
  )
  assert_true(@core.session_block_ids({ "session_id": "s1" }).is_empty())

  let encoded = @core.format_run_marker("block:1", 4321)
  assert_eq(
    @core.parse_run_marker(encoded),
    Some({ handle: "block:1", pid: Some(4321), }),
  )
  assert_eq(
    @core.parse_run_marker("block:legacy\n"),
    Some({ handle: "block:legacy", pid: None, }),
  )
  assert_eq(
    @core.parse_run_marker("{\"handle\":\"block:nopid\"}"),
    Some({ handle: "block:nopid", pid: None, }),
  )
  assert_eq(
    @core.parse_run_marker("{\"handle\":\"block:badpid\",\"pid\":0}"),
    Some({ handle: "block:badpid", pid: None, }),
  )
  assert_eq(
    @core.parse_run_marker("{\"handle\":\"block:frac\",\"pid\":1.5}"),
    Some({ handle: "block:frac", pid: None, }),
  )
  assert_eq(@core.parse_run_marker("   \n"), None)
  assert_eq(@core.parse_run_marker("{}"), None)
  assert_eq(@core.parse_run_marker("{\"handle\":\"  \"}"), None)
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
  // Without a root record, falls back to the first record's state (or None).
  let sub_only : Json = {
    "records": [
      { "id": "sub1", "state": "blocked" },
      { "id": "sub2", "state": "idle" },
    ],
  }
  assert_eq(@core.program_status_state(sub_only), Some("blocked"))
  assert_eq(@core.program_status_state({ "records": [{ "id": "sub1" }] }), None)
  assert_eq(@core.program_status_state({ "records": [Json::null()] }), None)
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
  assert_eq(
    @core.process_state({ "last_exit": true }),
    @core.ProcessState::Exited(exit_code=None),
  )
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

///|
test "Answer wire JSON round-trips all variants and rejects malformed payloads" {
  let cases : Array[(@core.Answer, Json)] = [
    (
      @core.Answer::Doctor(findings=[{ finding: "no rex", fix: "install rex", }]),
      { "findings": [{ "finding": "no rex", "fix": "install rex" }] },
    ),
    (@core.Answer::Ok, { "ok": true }),
    (@core.Answer::WorktreeCreated(path="/wt/1"), { "path": "/wt/1" }),
    (
      @core.Answer::Worktrees(worktrees=[
        { path: "/wt/1", name: "web#1", comment: "c", },
      ]),
      { "worktrees": [{ "path": "/wt/1", "name": "web#1", "comment": "c" }] },
    ),
    (@core.Answer::TerminalOpened(handle="block:1"), { "handle": "block:1" }),
    (@core.Answer::Delivered(delivery="submitted"), { "delivery": "submitted" }),
    (
      @core.Answer::ScreenRunning(lines=["a", "b"]),
      { "status": "running", "lines": ["a", "b"] },
    ),
    (@core.Answer::ScreenExited, { "status": "exited" }),
    (
      @core.Answer::Terminals(terminals=[{ handle: "block:1", title: "web#1", }]),
      { "terminals": [{ "handle": "block:1", "title": "web#1" }] },
    ),
    (
      @core.Answer::Refused(error="bad", faults=[
        { code: Usage, message: "bad", fix: "help", },
        { code: Backend, message: "err", fix: "doctor", },
      ]),
      {
        "error": "bad",
        "faults": [
          { "code": "usage", "message": "bad", "fix": "help" },
          { "code": "backend", "message": "err", "fix": "doctor" },
        ],
      },
    ),
  ]
  for c in cases {
    let json = ToJson::to_json(c.0)
    assert_eq(json, c.1)
    assert_eq(@json.from_json(json), c.0)
  }

  // Malformed payloads are refused by FromJson.
  let bad_answers : Array[Json] = [
    Json::null(),
    Json::empty_object(),
    { "findings": [{ "finding": "missing fix" }] },
    { "worktrees": [{ "path": "/wt/1" }] },
    { "terminals": [{ "handle": "block:1" }] },
    {
      "error": "e",
      "faults": [{ "code": "unknown", "message": "m", "fix": "f" }],
    },
    { "error": "e", "faults": [{ "code": 1, "message": "m", "fix": "f" }] },
    { "error": "e", "faults": [{ "code": "usage" }] },
  ]
  for bad in bad_answers {
    let parsed : @core.Answer? = Some(@json.from_json(bad)) catch { _ => None }
    assert_eq(parsed, None)
  }
}

///|
test "bracketed_paste_enabled reads mode 2004 from Rex modes JSON" {
  let off : Json = {
    "modes": [
      { "name": "wraparound", "number": 7, "set": true },
      { "name": "bracketed_paste", "number": 2004, "set": false },
    ],
  }
  assert_false(@core.bracketed_paste_enabled(off))
  let by_name : Json = { "modes": [{ "name": "bracketed_paste", "set": true }] }
  assert_true(@core.bracketed_paste_enabled(by_name))
  let by_num : Json = { "modes": [{ "number": 2004, "set": true }] }
  assert_true(@core.bracketed_paste_enabled(by_num))
  assert_false(@core.bracketed_paste_enabled(Json::empty_object()))
}

///|
test "prepare_send_chunks brackets, sanitizes, and chunks UTF-8 safely" {
  assert_eq(@core.prepare_send_chunks("", bracketed=true), [])
  assert_eq(@core.prepare_send_chunks("hi", bracketed=false), ["hi"])
  assert_eq(@core.prepare_send_chunks("hi", bracketed=true), [
    "\u{1b}[200~hi\u{1b}[201~",
  ])
  // Strips embedded and nested end-paste markers only when bracketed.
  assert_eq(
    @core.prepare_send_chunks(
      "a\u{1b}[201~b\u{1b}[20\u{1b}[201~1~c",
      bracketed=true,
    ),
    ["\u{1b}[200~abc\u{1b}[201~"],
  )
  assert_eq(@core.prepare_send_chunks("a\u{1b}[201~b", bracketed=false), [
    "a\u{1b}[201~b",
  ])
  // Tight boundary: 2-byte µ, 3-byte ─, 4-byte 🚀, and separate closing marker.
  let tight = @core.prepare_send_chunks(
    "123µ─🚀",
    bracketed=true,
    max_chunk_bytes=10,
  )
  assert_eq(tight.join(""), "\u{1b}[200~123µ─🚀\u{1b}[201~")
  for chunk in tight {
    assert_true(@core.utf8_byte_len(chunk) <= 10L)
  }
  assert_eq(tight.last(), Some("\u{1b}[201~"))

  // Minimum chunk clamp and exact UTF-8 width boundaries (2-, 3-, and 4-byte).
  assert_eq(
    @core.prepare_send_chunks("abcdefghij", bracketed=false, max_chunk_bytes=1),
    ["abcdefghij"],
  )
  assert_eq(
    @core.prepare_send_chunks("1234", bracketed=true, max_chunk_bytes=1),
    ["\u{1b}[200~1234", "\u{1b}[201~"],
  )
  assert_eq(
    @core.prepare_send_chunks("µµµµµ", bracketed=false, max_chunk_bytes=10),
    ["µµµµµ"],
  )
  assert_eq(
    @core.prepare_send_chunks("───", bracketed=false, max_chunk_bytes=10),
    ["───"],
  )
  assert_eq(
    @core.prepare_send_chunks(
      "🚀🚀🚀",
      bracketed=false,
      max_chunk_bytes=10,
    ),
    ["🚀🚀", "🚀"],
  )

  // Long (>2 KB) message containing 12.50µs and box-drawing characters.
  let report = "─".repeat(300) +
    "Min:                                                 12.50µs | Max: 393.66ms\n" +
    "• item … " +
    "a".repeat(1200) +
    "END"
  assert_true(@core.utf8_byte_len(report) > 2048L)
  for bracketed in [true, false] {
    let chunks = @core.prepare_send_chunks(report, bracketed~)
    assert_true(chunks.length() > 4)
    for chunk in chunks {
      assert_true(@core.utf8_byte_len(chunk) <= 500L)
    }
    let joined = chunks.join("")
    if bracketed {
      assert_eq(joined, "\u{1b}[200~" + report + "\u{1b}[201~")
    } else {
      assert_eq(joined, report)
    }
  }
}

///|
test "utf8_byte_len measures UTF-8 bytes and unaligned blob_read replacement prefix" {
  assert_eq(@core.utf8_byte_len(""), 0L)
  assert_eq(@core.utf8_byte_len("abc"), 3L)
  assert_eq(@core.utf8_byte_len("µ─🚀"), 9L)
  assert_eq(@core.utf8_byte_len("abc", unaligned=true), 3L)
  assert_eq(@core.utf8_byte_len("\u{FFFD}─", unaligned=true), 4L)
  assert_eq(@core.utf8_byte_len("\u{FFFD}\u{FFFD}─", unaligned=true), 5L)
  assert_eq(
    @core.utf8_byte_len("\u{FFFD}\u{FFFD}\u{FFFD}─", unaligned=true),
    6L,
  )
  assert_eq(
    @core.utf8_byte_len("\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}a", unaligned=true),
    7L,
  )
  assert_eq(@core.utf8_byte_len("a\u{FFFD}b", unaligned=true), 5L)
  assert_eq(@core.utf8_byte_len("\u{FFFD}─"), 6L)
}
