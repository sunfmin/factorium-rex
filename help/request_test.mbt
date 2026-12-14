///|
/// A tool of one request, `note`, with the verbs `add` and `drop`: `--title`
/// beside every verb, `--count` (a whole number) of `add` alone, `--key`
/// of `drop` alone, and `fields` after them; `add` is helped by `add`.
priv enum Req {
  Note(Array[@help.Arg], String)
}

///|
impl @help.Command for Req with fn help(self) {
  match self {
    Note(fields, add) =>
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
          ..fields,
        ],
      )
  }
}

///|
fn notes(
  fields~ : Array[@help.Arg] = [],
  add~ : String = "Adds a note.",
) -> @help.Help[Req] {
  @help.Help::new("tool", text="Does things.", commands=[Note(fields, add)])
}

///|
/// `argv` of `notes()`, as `Help::request` reads it.
fn asked(argv : Array[String]) -> Result[Json, String] {
  let help = notes()
  match help.parse(argv) {
    Run(command, matches) => help.request(command, matches)
    Answer(text) | Refused(text) => Err(text)
  }
}

///|
fn faults_of(help : @help.Help[Req]) -> Array[String] {
  try {
    @help.check(help)
    []
  } catch {
    @help.Faults(faults) => faults
  }
}

///|
test "a verb's request holds its own fields and those beside every verb" {
  let json = asked(["note", "add", "--title", "hi", "--count", "3"]).unwrap()
  assert_eq(json, {
    "command": "note",
    "verb": "add",
    "title": "hi",
    "count": 3,
  })
}

///|
test "the source binds a verb's fields and those beside every verb" {
  let source = notes().request_source(rewrite="tool gen")
  assert_true(source.contains("Note(Add(count~), title~)"))
  assert_true(source.contains("`note add`: Adds a note."))
  assert_true(source.contains("`note drop`: Drops a note."))
}

///|
/// A request of `command` alone, read as the generated `FromJson` reads one.
priv struct Bare(String)

///|
impl @json.FromJson for Bare with fn from_json(json, path) {
  let fields = @help.Fields::new(json, path)
  let command = fields.command()
  fields.end()
  Bare(command)
}

///|
test "a request with a key it does not take is refused" {
  let bare : Bare = @json.from_json({ "command": "note" })
  assert_eq(bare.0, "note")
  let refused = try {
    let _ : Bare = @json.from_json({ "command": "note", "extra": 1 })
    false
  } catch {
    _ => true
  }
  assert_true(refused)
}

///|
test "a second field of a key is a fault when either applies to every verb" {
  let faults = faults_of(
    notes(fields=[
      @help.Arg::option("key-again", help="Again.", field=Text, key="key"),
    ]),
  )
  assert_true(faults.iter().any(f => f.contains("a second field `key`")))
}

///|
test "fields of different keys are no fault" {
  assert_eq(faults_of(notes()), [])
}

///|
/// A request of `command` and an optional `title`, read as the generated
/// `FromJson` reads one.
priv struct Titled(String, String?)

///|
impl @json.FromJson for Titled with fn from_json(json, path) {
  let fields = @help.Fields::new(json, path)
  let command = fields.command()
  let title : String? = fields.optional("title")
  fields.end()
  Titled(command, title)
}

///|
test "a request's field the reader took is no extra key" {
  let titled : Titled = @json.from_json({ "command": "note", "title": "hi" })
  assert_eq(titled.0, "note")
  assert_eq(titled.1, Some("hi"))
}

///|
test "a field of a verb the command lacks is a fault" {
  let faults = faults_of(
    notes(fields=[
      @help.Arg::option("nope", help="None.", field=Text, verbs=["nope"]),
    ]),
  )
  assert_true(faults.iter().any(f => f.contains("no verb `nope`")))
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
  assert_true(lines.iter().any(line => line.contains("`note add`: Adds")))
  assert_true(lines.iter().any(line => line.contains("to end it.")))
  assert_true(lines.filter(line => line.contains("another word")).length() > 1)
}
