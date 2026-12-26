///|
/// A one-command tool, for the manual's topics and faults.
priv enum Cmd {
  Go(Array[@help.Arg])
}

///|
impl @help.Command for Cmd with fn help(self) {
  match self {
    Go(args) => @help.CommandHelp::new("go", group="Run", text="Goes.", args~)
  }
}

///|
fn tool(
  args~ : Array[@help.Arg] = [],
  cmd_args~ : Array[@help.Arg] = [],
) -> @help.Help[Cmd] {
  @help.Help::new("tool", text="Does things.", args~, commands=[Go(cmd_args)])
}

///|
test "a topic is a line of the index under Topics, after the commands" {
  let index = tool()
    .topic(@help.Topic::new("words", "Terms live in one place. More here."))
    .index()
  let topics = index.find("\n## Topics\n\n").unwrap()
  assert_true(index.find("\n## Commands\n").unwrap() < topics)
  assert_true(index.contains("- `tool help words`: Terms live in one place.\n"))
}

///|
test "a topic is a page of the manual under Topics, after the commands" {
  let manual = tool()
    .topic(@help.Topic::new("words", "Terms live in one place. More here."))
    .manual()
  let topics = manual.find("\n## Topics\n").unwrap()
  assert_true(manual.find("\n## Commands\n").unwrap() < topics)
  assert_true(
    manual[topics:].contains("`tool help words`") &&
    manual[topics:].contains("Terms live in one place. More here."),
  )
}

///|
test "a manual with no topic has no Topics heading" {
  assert_false(tool().manual().contains("## Topics"))
}

///|
test "an argument without help is a fault, the tool's or its command's" {
  let help = tool(args=[@help.Arg::flag("loud", help=" ")], cmd_args=[
    @help.Arg::flag("fast", help=""),
  ])
  let (faults, shown) = try {
    @help.check(help)
    ([], "")
  } catch {
    @help.Faults(faults) as err => (faults, Show::to_string(err))
  }
  assert_true(faults.contains("`--fast` of `tool go` has no help"))
  assert_true(faults.contains("`--loud` of `tool` has no help"))
  assert_eq(faults.length(), 2)
  assert_eq(shown, faults.join("\n"))
}

///|
test "argument help prints a nonempty default and omits an empty one" {
  let help = tool(cmd_args=[
    @help.Arg::option("port", help="Port.", default="8080"),
    @help.Arg::option("tag", help="Tag.", default=""),
  ])
  let text = help.command_help("go")
  assert_true(text.contains("  - Default: `8080`\n"))
  assert_false(text.contains("  - Default: ``\n"))
}

///|
priv enum ReqCmd {
  Req(String, Array[@help.Arg])
}

///|
impl @help.Command for ReqCmd with fn help(self) {
  match self {
    Req(name, args) =>
      @help.CommandHelp::new(
        name,
        group="Run",
        text="Runs.",
        args~,
        request=true,
      )
  }
}

///|
fn req_tool(commands : Array[ReqCmd]) -> @help.Help[ReqCmd] {
  @help.Help::new("tool", text="Does things.", commands~)
}

///|
test "request includes shared and verb-specific fields and drops empty values" {
  let help = req_tool([
    Req("work", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts it."),
        ("stop", "Stops it."),
      ]),
      @help.Arg::option("host", help="Host.", field=Text),
      @help.Arg::option("port", help="Port.", field=Whole, verbs=["start"]),
      @help.Arg::option("note", help="Note.", field=Optional(Text), verbs=[
        "start",
      ]),
    ]),
  ])
  match
    help.parse(["work", "start", "--host", "box", "--port", "80", "--note", ""]) {
    @help.Run(cmd, matches) =>
      assert_eq(
        help.request(cmd, matches),
        Ok(
          @help.tagged(
            "work",
            [
              ("host", Json::string("box")),
              ("port", Json::number(80.0)),
              ("note", Json::null()),
            ],
            verb="start",
          ),
        ),
      )
    _ => fail("expected Run")
  }
}

///|
test "request_source groups each command's verbs with its own help" {
  let help = req_tool([
    Req("alpha", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts alpha."),
        ("stop", "Stops alpha."),
      ]),
    ]),
    Req("beta", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("ping", "Pings beta."),
      ]),
    ]),
    Req("dry--run", []),
  ])
  let src = help.request_source(rewrite="tool")
  assert_true(
    src.contains(
      "pub(all) enum AlphaVerb {\n  /// `alpha start`: Starts alpha.\n  Start\n  /// `alpha stop`: Stops alpha.\n  Stop\n}\n",
    ),
  )
  assert_true(
    src.contains(
      "pub(all) enum BetaVerb {\n  /// `beta ping`: Pings beta.\n  Ping\n}\n",
    ),
  )
  assert_true(src.contains("  DryRun\n"))
  // A command without verbs closes no verb enum: no stray brace after the last.
  assert_true(
    src.contains("  Ping\n}\n\n///|\n/// The request as JSON"),
    msg=src,
  )
}

///|
#derive(Eq, Debug)
priv struct SimpleReq {
  command : String
}

///|
impl @json.FromJson for SimpleReq with fn from_json(json, path) {
  let fields = @help.Fields::new(json, path)
  let command = fields.command()
  fields.end()
  { command, }
}

///|
test "Fields::end accepts read keys and rejects an extra key" {
  let ok : SimpleReq = @json.from_json(
    Json::object({ "command": Json::string("go") }),
  )
  assert_eq(ok, { command: "go", })
  let rejected = try {
    let _ : SimpleReq = @json.from_json(
      Json::object({
        "command": Json::string("go"),
        "extra": Json::string("nope"),
      }),
    )
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "shared and verb-specific fields claiming the same key is a fault" {
  let bad = req_tool([
    Req("work", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts it."),
        ("stop", "Stops it."),
      ]),
      @help.Arg::option("host", help="Shared host.", field=Text),
      @help.Arg::option("target", help="Verb host.", key="host", field=Text, verbs=[
        "start",
      ]),
    ]),
  ])
  let faults = try {
    @help.check(bad)
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_true(
    faults.contains("`--target <target>` of `tool work`: a second field `host`"),
  )
  let good = req_tool([
    Req("work", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts it."),
        ("stop", "Stops it."),
      ]),
      @help.Arg::option(
        "start-host",
        help="Start host.",
        key="host",
        field=Text,
        verbs=["start"],
      ),
      @help.Arg::option(
        "stop-host",
        help="Stop host.",
        key="host",
        field=Text,
        verbs=["stop"],
      ),
    ]),
  ])
  @help.check(good)
}

///|
test "topic_help answers manual for all, one page for a topic, and faults for unknown" {
  let help = tool()
    .constant("limit", 5)
    .topic(
      @help.Topic::new(
        "words", "Terms live in one place. Limit is {const:limit}.",
      ),
    )
  assert_eq(help.topic_help("all"), help.manual())
  let page = help.topic_help("words")
  assert_true(page.has_prefix("# `tool help words`\n"))
  assert_true(page.contains("Terms live in one place. Limit is 5."))
  assert_false(page.contains("## Commands"))
  let faults = try {
    let _ = help.topic_help("missing")
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_eq(faults, ["no topic `missing`; topics are `words`"])
  let bad = tool().topic(@help.Topic::new("broken", "Uses {const:unknown}."))
  let broken_faults = try {
    let _ = bad.topic_help("broken")
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_true(broken_faults.length() > 0)
}

///|
#derive(Eq, Debug)
priv enum PathCmd {
  Hidden
  Ping
  Work
}

///|
impl @help.Command for PathCmd with fn help(self) {
  match self {
    Hidden => @help.CommandHelp::new("hidden", group="Run", text="Not served.")
    Ping =>
      @help.CommandHelp::new(
        "ping",
        group="Run",
        text="\n  Pings {const:count} times.\nMore detail.",
      )
    Work =>
      @help.CommandHelp::new(
        "work",
        group="Run",
        text="Works on items.\nSecond line.",
        args=[
          @help.Arg::positional("verb", help="Action.", values=[
            ("start", "Starts."),
            ("stop", "Stops."),
          ]),
        ],
      )
  }
}

///|
test "paths derives served command and verb paths with expanded first lines" {
  let help = @help.Help::new("tool", text="Does things.", commands=[
    Hidden,
    Ping,
    Work,
  ]).constant("count", 3)
  assert_eq(help.paths(served=c => !(c is Hidden)), [
    (Ping, "/ping", "Pings 3 times."),
    (Work, "/work/start", "Works on items."),
    (Work, "/work/stop", "Works on items."),
  ])
}

///|
#derive(Eq, Debug)
priv struct FullReq {
  command : String
  verb : String?
  host : String
  port : Int32
  note : String?
}

///|
impl @json.FromJson for FullReq with fn from_json(json, path) {
  let fields = @help.Fields::new(json, path)
  let command = fields.command()
  let verb = fields.verb()
  match (command, verb) {
    ("work", Some("start")) | ("ping", None) => {
      let host : String = fields.need("host")
      let port : Int32 = fields.or("port", 8080)
      let note : String? = fields.optional("note")
      fields.end()
      { command, verb, host, port, note, }
    }
    _ => raise fields.unknown(command, verb)
  }
}

///|
fn decode_full_err(json : Json) -> String {
  try {
    let _ : FullReq = @json.from_json(json)
    ""
  } catch {
    err => err.to_string()
  }
}

///|
test "Fields decodes verb, need, or, optional and reports missing, bad verb, and unknown commands" {
  let with_values : FullReq = @json.from_json(
    Json::object({
      "command": Json::string("work"),
      "verb": Json::string("start"),
      "host": Json::string("box"),
      "port": Json::number(9000.0),
      "note": Json::string("hi"),
    }),
  )
  assert_eq(with_values, {
    command: "work",
    verb: Some("start"),
    host: "box",
    port: 9000,
    note: Some("hi"),
  })
  let with_defaults : FullReq = @json.from_json(
    Json::object({
      "command": Json::string("ping"),
      "host": Json::string("box"),
    }),
  )
  assert_eq(with_defaults, {
    command: "ping",
    verb: None,
    host: "box",
    port: 8080,
    note: None,
  })
  let with_null_optional : FullReq = @json.from_json(
    Json::object({
      "command": Json::string("ping"),
      "host": Json::string("box"),
      "note": Json::null(),
    }),
  )
  assert_eq(with_null_optional, {
    command: "ping",
    verb: None,
    host: "box",
    port: 8080,
    note: None,
  })
  assert_true(
    decode_full_err(
      Json::object({
        "command": Json::string("work"),
        "verb": Json::number(1.0),
      }),
    ).contains("a request's `verb` is a string"),
  )
  assert_true(
    decode_full_err(Json::object({ "command": Json::string("ping") })).contains(
      "the request names no `host`",
    ),
  )
  assert_true(
    decode_full_err(
      Json::object({
        "command": Json::string("work"),
        "verb": Json::string("nope"),
      }),
    ).contains("no command `work nope`"),
  )
  assert_true(
    decode_full_err(Json::object({ "command": Json::string("nope") })).contains(
      "no command `nope`",
    ),
  )
}

///|
test "parse refuses unlisted positional and option values and argparse failures" {
  let help = req_tool([
    Req("work", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts."),
        ("stop", "Stops."),
      ]),
      @help.Arg::option("mode", help="Mode.", values=[
        ("fast", "Fast."),
        ("slow", "Slow."),
      ]),
    ]),
  ])
  match help.parse(["work", "bogus", "--mode", "bad"]) {
    @help.Refused(why) =>
      assert_eq(
        why, "`<verb>` takes `start`, `stop`, not `bogus`; `--mode` takes `fast`, `slow`, not `bad`; run `tool work --help`",
      )
    _ => fail("expected Refused")
  }
  match help.parse(["work", "start", "--unknown"]) {
    @help.Refused(why) => {
      assert_true(why.contains("--unknown"))
      assert_true(why.has_suffix("; run `tool work --help`"))
    }
    _ => fail("expected Refused")
  }
  assert_eq(help.command_named(["nosuch", "--", "work"]), None)
  match help.parse(["nosuch"]) {
    @help.Refused(why) => {
      assert_false(why.has_prefix("error: "))
      assert_true(why.contains("nosuch"))
      assert_true(why.has_suffix("; run `tool --help`"))
    }
    _ => fail("expected Refused")
  }
}

///|
test "request decodes optional, list, default fallback, and refuses missing or non-whole values" {
  let help = req_tool([
    Req("run", [
      @help.Arg::positional("id", help="Target id.", required=false, field=Text),
      @help.Arg::option("host", help="Host.", value_name="HOST", field=Text),
      @help.Arg::option("retries", help="Retries.", default="3", field=Whole),
      @help.Arg::option("max", help="Max.", field=Optional(Whole)),
      @help.Arg::option(
        "port",
        help="Ports.",
        repeatable=true,
        field=List(Whole),
      ),
    ]),
  ])
  match
    help.parse([
      "run", "item-1", "--host", "box", "--retries", "", "--max", "5", "--port",
      "80", "--port", "443",
    ]) {
    @help.Run(cmd, matches) =>
      assert_eq(
        help.request(cmd, matches),
        Ok(
          @help.tagged("run", [
            ("id", Json::string("item-1")),
            ("host", Json::string("box")),
            ("retries", Json::number(3.0)),
            ("max", Json::number(5.0)),
            ("port", Json::array([Json::number(80.0), Json::number(443.0)])),
          ]),
        ),
      )
    _ => fail("expected Run")
  }
  match help.parse(["run", "item-1", "--host", "box", "--port", "bad"]) {
    @help.Run(cmd, matches) =>
      assert_eq(
        help.request(cmd, matches),
        Err("`--port` is a whole number, not `bad`"),
      )
    _ => fail("expected Run")
  }
  match help.parse(["run", "item-1"]) {
    @help.Run(cmd, matches) =>
      assert_eq(
        help.request(cmd, matches),
        Err("`tool run` takes `--host <HOST>`"),
      )
    _ => fail("expected Run")
  }
  match help.parse(["run", "--host", "box"]) {
    @help.Run(cmd, matches) =>
      assert_eq(help.request(cmd, matches), Err("`tool run` takes `<id>`"))
    _ => fail("expected Run")
  }
}

///|
priv enum SampleCode {
  Good
  Blank
}

///|
impl @help.Table for SampleCode with fn code(self) {
  match self {
    Good => "good"
    Blank => "blank"
  }
}

///|
impl @help.Table for SampleCode with fn help(self) {
  match self {
    Good => "Explained."
    Blank => "   "
  }
}

///|
test "check reports empty table code help and invalid topic names or openings" {
  let bad = tool()
    .table("codes", [Good, Blank])
    .topic(@help.Topic::new("all", "Reserved name."))
    .topic(@help.Topic::new("dup", "First copy."))
    .topic(@help.Topic::new("dup", "Second copy."))
    .topic(@help.Topic::new("nosent", "- Not a sentence"))
  let faults = try {
    @help.check(bad)
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_eq(faults, [
    "the code `blank` has no help", "a topic is named `all`, which `tool help all` answers with the whole manual",
    "two topics are named `dup`", "topic `nosent` does not open with a sentence",
  ])
  let good = tool()
    .table("codes", [Good])
    .topic(@help.Topic::new("notes", "Opens with a sentence."))
  @help.check(good)
}

///|
test "request_source emits field types, defaults, and nullable JSON codecs" {
  let help = req_tool([
    Req("sync", [
      @help.Arg::option("host", help="Host.", field=Text),
      @help.Arg::option("tag", help="Tag.", default="main", field=Text),
      @help.Arg::option("retries", help="Retries.", default="3", field=Whole),
      @help.Arg::flag("dry-run", help="Dry run.", field=Switch),
      @help.Arg::option("mode", help="Mode.", field=Code("Mode")),
      @help.Arg::option("note", help="Note.", field=Optional(Text)),
      @help.Arg::option(
        "port",
        help="Ports.",
        repeatable=true,
        field=List(Whole),
      ),
    ]),
  ])
  let src = help.request_source(rewrite="tool")
  assert_true(
    src.contains(
      "Sync(host~ : String, tag~ : String, retries~ : Int32, dry_run~ : Bool, mode~ : Mode, note~ : String?, port~ : Array[Int32])",
    ),
  )
  assert_true(src.contains("host=fields.need(\"host\")"))
  assert_true(src.contains("tag=fields.or(\"tag\", \"main\")"))
  assert_true(src.contains("retries=fields.or(\"retries\", 3)"))
  assert_true(src.contains("dry_run=fields.or(\"dry_run\", false)"))
  assert_true(src.contains("note=fields.optional(\"note\")"))
  assert_true(src.contains("(\"note\", @help.nullable(note))"))
  assert_true(src.contains("(\"port\", ToJson::to_json(port))"))
}

///|
priv enum NoReqCmd {
  HelpLike(Array[@help.Arg])
}

///|
impl @help.Command for NoReqCmd with fn help(self) {
  match self {
    HelpLike(args) =>
      @help.CommandHelp::new(
        "help",
        group="Help",
        text="Shows help.",
        args~,
        request=false,
      )
  }
}

///|
test "check reports invalid request field declarations" {
  let non_request = @help.Help::new("tool", text="Does things.", commands=[
    HelpLike([@help.Arg::option("host", help="Host.", field=Text)]),
  ])
  let non_request_faults = try {
    @help.check(non_request)
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_eq(non_request_faults, [
    "`--host <host>` of `tool help` declares a field, and the command is no request",
  ])
  let bad = req_tool([
    Req("work", [
      @help.Arg::positional("verb", help="Action.", values=[
        ("start", "Starts."),
      ]),
      @help.Arg::flag("loud", help="Loud.", field=Text),
      @help.Arg::option("quiet", help="Quiet.", field=Switch),
      @help.Arg::option("items", help="Items.", field=List(Text)),
      @help.Arg::option("tag", help="Tag.", key="command", field=Text),
      @help.Arg::option("host", help="Host.", field=Text, verbs=["ghost"]),
    ]),
  ])
  let faults = try {
    @help.check(bad)
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_eq(faults, [
    "`--loud` of `tool work`: a flag's field, and only a flag's, is `Switch`", "`--quiet <quiet>` of `tool work`: a flag's field, and only a flag's, is `Switch`",
    "`--items <items>` of `tool work`: a `List` field is a repeatable option's",
    "`--tag <tag>` of `tool work`: its key `command` is the request's tag", "`--host <host>` of `tool work`: no verb `ghost`; its verbs are `start`",
  ])
}

///|
test "parse answers --help or -h with the index, or the help of the command it follows, and refuses a faulty manual" {
  let help = tool()
  match help.parse(["--help"]) {
    @help.Answer(text) => assert_eq(text, help.index())
    _ => fail("expected the index")
  }
  match help.parse(["go", "-h"]) {
    @help.Answer(text) => assert_eq(text, help.command_help("go"))
    _ => fail("expected go's help")
  }
  match help.parse(["--help", "go"]) {
    @help.Answer(text) => assert_eq(text, help.command_help("go"))
    _ => fail("expected go's help")
  }
  match help.parse(["go", "--", "--help"]) {
    @help.Answer(_) =>
      fail("a --help after -- is an argument, not a request for help")
    _ => ()
  }
  let faulty = @help.Help::new("tool", text="Codes: {table:nosuch}.", commands=[
    Go([]),
  ])
  match faulty.parse(["--help"]) {
    @help.Refused(why) => assert_true(why.contains("nosuch"))
    _ => fail("expected Refused")
  }
}

///|
test "a help: link must name a topic; a malformed one is not a link" {
  let faults = try {
    @help.check(
      @help.Help::new(
        "tool",
        text="See [words](help:words), [gone](help:gone) and [odd](help:a b).",
        commands=[Go([])],
      ).topic(@help.Topic::new("words", "Terms live in one place.")),
    )
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_eq(faults.length(), 1)
  assert_true(faults[0].contains("the link `help:gone` names no topic"))
}

///|
test "nullable writes an option's value, or null, never MoonBit's array form" {
  assert_eq(@help.nullable(Some(4)), Json::number(4))
  assert_eq(@help.nullable((None : Int32?)), Json::null())
  assert_eq(@help.nullable(Some("a")), Json::string("a"))
}

///|
test "multiline value help indents continuation lines under the item and keeps blank lines bare" {
  let help = tool(cmd_args=[
    @help.Arg::option("mode", help="Mode.", values=[
      ("fast", "Runs fast.\n\nSkips extras."),
    ]),
  ])
  let text = help.command_help("go")
  assert_true(
    text.contains("    - `fast`: Runs fast.\n\n      Skips extras.\n"),
    msg=text,
  )
}

///|
/// A tool whose commands differ only in how they answer.
priv enum AnswerCmd {
  Say
  Watch
  Export
}

///|
impl @help.Command for AnswerCmd with fn help(self) {
  match self {
    Say => @help.CommandHelp::new("say", group="Run", text="Says.")
    Watch =>
      @help.CommandHelp::new("watch", group="Run", text="Watches.", stream=true)
    Export =>
      @help.CommandHelp::new("export", group="Run", text="Exports.", json=true)
  }
}

///|
test "a stream and a json command answer JSON without --json, named in its help; another only with it" {
  let help = @help.Help::new("tool", text="Does things.", commands=[
    Say,
    Watch,
    Export,
  ])
  assert_true(
    help
    .manual()
    .contains("These answer JSON with or without it: `watch`, `export`."),
  )
  assert_true(help.json(["watch"]))
  assert_true(help.json(["export"]))
  assert_false(help.json(["say"]))
  assert_true(help.json(["say", "--json"]))
}

///|
test "--json declared by hand is a fault, the tool's or its command's" {
  let own = @help.Arg::flag("json", help="By hand.")
  for help in [tool(args=[own]), tool(cmd_args=[own])] {
    let faults = try {
      @help.check(help)
      []
    } catch {
      @help.Faults(faults) => faults
    }
    assert_eq(faults, [
      "`--json` of `tool` is declared by hand: it is the help library's shared flag, so remove the declaration and read it with `Help::json`",
    ])
  }
}

///|
test "words leaves a blank line inside a text empty, never indented" {
  assert_eq(
    @help.words(Json::object({ "note": Json::string("one\n\ntwo") })),
    "note:\n  one\n\n  two",
  )
}

///|
test "a refused argv is answered as its command answers: --json before `--`, or a json command" {
  let help = @help.Help::new("tool", text="Does things.", commands=[Say, Export])
  assert_true(help.json(["say", "--bogus", "--json"]))
  assert_true(help.json(["export", "--bogus"]))
  assert_false(help.json(["say", "--bogus"]))
  assert_false(help.json(["say", "--bogus", "--", "--json"]))
}

///|
test "words writes an empty value as none, and a number or a boolean as itself" {
  assert_eq(
    @help.words({ "a": null, "b": [], "c": {}, "d": 3, "e": true }),
    "a: none\nb: none\nc: none\nd: 3\ne: true",
  )
}

///|
/// A tool whose one command takes an argument of its own and the tool's.
fn shared_tool() -> @help.Help[Cmd] {
  tool(args=[@help.Arg::flag("loud", help="Shouts.")], cmd_args=[
    @help.Arg::flag("fast", help="Hurries."),
  ])
}

///|
test "the manual lists the tool's arguments on its own page alone, and says each command takes them" {
  let manual = shared_tool().manual()
  let commands = manual.find("## Commands\n").unwrap()
  assert_true(manual[:commands].contains("- `--loud`: Shouts.\n"))
  assert_eq(
    manual[commands:].to_owned(),
    (
      #|## Commands
      #|
      #|Each command takes the arguments of `tool` above too; they are not repeated under it.
      #|
      #|### Run
      #|
      #|#### `tool go`
      #|
      #|Goes.
      #|
      #|##### Usage
      #|
      #|```
      #|tool go [OPTIONS]
      #|```
      #|
      #|##### Arguments
      #|
      #|- `--fast`: Hurries.
      #|
    ),
  )
}

///|
test "a command's own page lists the tool's arguments after its own" {
  assert_true(
    shared_tool()
    .command_help("go")
    .contains("\n## Arguments\n\n- `--fast`: Hurries.\n- `--loud`: Shouts.\n"),
  )
}

///|
test "the manual of a tool that shares no argument, its command's `--json` its own, says nothing of shared ones" {
  let help = tool(cmd_args=[@help.Arg::flag("json", help="Answers JSON.")])
  assert_true(help.manual().contains("## Commands\n\n### Run\n"))
}
