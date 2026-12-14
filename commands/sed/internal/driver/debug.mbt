///|
priv struct Trace {
  listing : Array[Bytes]
  output : @stream.BlockWriter
  mut depth : Int32
}

///|
async fn Trace::start(
  commands : Array[Command],
  output : @stream.BlockWriter,
) -> Trace {
  let trace : Trace = {
    listing: commands.map(command => {
      @bytere.bytes(command.describe(commands) + "\n")
    }),
    output,
    depth: 1,
  }
  output.write_bytes(b"SED PROGRAM:\n")
  for i, command in commands {
    trace.command(i, command, listing=true)
  }
  trace.depth = 0
  trace
}

///|
// GNU updates indentation for commands actually visited, even if a branch
// leaves a block without visiting the closing brace.
async fn Trace::command(
  self : Trace,
  pc : Int32,
  command : Command,
  listing~ : Bool = false,
) -> Unit {
  if !listing {
    self.output.write_bytes(b"COMMAND: ")
  }
  if command.action is EndGroup {
    self.depth -= 1
  }
  if self.depth > 0 {
    self.output.write_bytes(Bytes::make(self.depth * 2, b' '))
  }
  self.output.write_bytes(self.listing[pc])
  if command.action is Group(_) {
    self.depth += 1
  }
}

///|
async fn Trace::input(self : Trace, input : Input, pattern : Space) -> Unit {
  let path = if input.path == "-" { "STDIN" } else { input.path }
  self.output.write_bytes(
    @bytere.bytes(@bytere.argument("INPUT:   '\{path}' line \{input.number}\n")),
  )
  self.space(pattern)
}

///|
async fn Trace::space(
  self : Trace,
  space : Space,
  held~ : Bool = false,
) -> Unit {
  self.output.write_bytes(if held { b"HOLD:    " } else { b"PATTERN: " })
  self.output.write_bytes(
    @bytere.bytes(@program.debug_text(space.text()) + "\n"),
  )
}
