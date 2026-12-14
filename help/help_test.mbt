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
  let faults = try {
    @help.check(help)
    []
  } catch {
    @help.Faults(faults) => faults
  }
  assert_true(faults.contains("`--fast` of `tool go` has no help"))
  assert_true(faults.contains("`--loud` of `tool` has no help"))
}

///|
test "an option's default is shown, and an empty one is not" {
  let page = tool(cmd_args=[
    @help.Arg::option("size", help="Its size.", default="7"),
    @help.Arg::option("name", help="Its name.", default=""),
  ]).command_help("go")
  assert_true(page.contains("  - Default: `7`\n"))
  assert_false(page.contains("  - Default: ``"))
}
