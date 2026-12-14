///|
/// A tool of one request, `note`, with the verbs `add` and `drop`: `--title`
/// beside every verb, `--count` (a whole number) of `add` alone, and `--key`
/// of `drop` alone; `add` is helped by `add`.
priv enum Req {
  Note(String)
}

///|
impl @help.Command for Req with fn help(self) {
  match self {
    Note(add) =>
      @help.CommandHelp::new(
        "note",
        group="Run",
        text="Keeps notes.",
        request=true,
        args=[
          @help.Arg::positional("verb", help="What to do.", required=true, values=[
            ("add", add),
            ("drop", "Drops a note."),
          ]),
          @help.Arg::option("title", help="Its title.", field=Text),
          @help.Arg::option("count", help="How many.", field=Whole, verbs=[
            "add",
          ]),
          @help.Arg::option("key", help="Which one.", field=Text, verbs=["drop"]),
        ],
      )
  }
}

///|
fn notes(add~ : String = "Adds a note.") -> @help.Help[Req] {
  @help.Help::new("tool", text="Does things.", commands=[Note(add)])
}

///|
test "the source binds a verb's fields and those beside every verb" {
  let source = notes().request_source(rewrite="tool gen")
  assert_true(source.contains("Note(Add(count~), title~)"))
  assert_true(source.contains("`note add`: Adds a note."))
  assert_true(source.contains("`note drop`: Drops a note."))
}

///|
test "a verb's doc comment wraps at 80 columns" {
  let add = "Adds a note, " + "and then another word ".repeat(8) + "to end it."
  let lines = notes(add~)
    .request_source(rewrite="tool gen")
    .split("\n")
    .filter(line => line.contains("///"))
    .to_array()
  assert_true(lines.iter().all(line => line.length() <= 80))
  assert_true(lines.iter().any(line => line.contains("to end it.")))
  assert_true(lines.filter(line => line.contains("another word")).length() > 1)
}
