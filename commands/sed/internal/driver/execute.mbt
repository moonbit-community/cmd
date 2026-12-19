///|
priv struct Runtime {
  list_width : Int32
  posix_eof : Bool
  trace : Trace?
  mut previous : PreparedPattern?
  mut missing_newline : Bool
  mut quit_status : Int32?
  delimiter : Byte
  output : @stream.BlockWriter
}

///|
fn PatternRef::resolve(
  self : PatternRef,
  runtime : Runtime,
) -> PreparedPattern raise {
  match self {
    Explicit(pattern) => {
      runtime.previous = Some(pattern)
      pattern
    }
    Previous =>
      match runtime.previous {
        Some(pattern) => pattern
        None => fail("no previous regular expression")
      }
  }
}

///|
async fn Address::matches(
  self : Address,
  input : Input,
  space : Space,
  runtime : Runtime,
) -> Bool {
  match self {
    Number(n) => n == input.number
    Every(n, step) => input.number >= n && (input.number - n) % step == 0
    Last => !input.has_next()
    Search(re) => re.resolve(runtime).matches(space)
  }
}

///|
async fn Command::selected(
  self : Command,
  first : Address,
  input : Input,
  space : Space,
  runtime : Runtime,
) -> Bool {
  guard self.last is Some(end) else {
    return first.matches(input, space, runtime) != self.invert
  }
  let line = input.number
  let (start, exact_start) = match self.range {
    Active(n) => (n, false)
    Inactive | Closed => {
      if first is Number(n) {
        if self.range is Closed || line < n {
          return self.invert
        }
      } else if !first.matches(input, space, runtime) {
        return self.invert
      }
      self.range = Active(line)
      // A regex end is first tested on the next visit.
      if end is At(Search(_)) {
        return !self.invert
      }
      (line, !(first is Number(n) && line > n))
    }
  }
  let ended = match end {
    At(Number(n)) => line >= n
    At(address) => address.matches(input, space, runtime)
    After(n) => line - start >= n
    NextMultiple(n) => line / n > start / n
    Immediate => true
  }
  if ended {
    self.range = Closed
    // A branch can skip a numeric end. Only an exact start still matches.
    if end is At(Number(n)) && line > n {
      return exact_start != self.invert
    }
  }
  !self.invert
}

///|
// Strategy: sed-record-output
fn output_record(
  space : Space,
  missing_newline : Bool,
  delimiter~ : Byte = b'\n',
) -> FixedArray[Byte] {
  let bytes = space.bytes()
  let prefix = if missing_newline { 1 } else { 0 }
  let suffix = if space.terminated { 1 } else { 0 }
  let output = FixedArray::make(prefix + bytes.length() + suffix, delimiter)
  output.blit_from_bytesview(prefix, bytes)
  output
}

///|
fn Runtime::buffer_space(
  self : Runtime,
  space : Space,
) -> FixedArray[Byte]? raise {
  let output = output_record(
    space,
    self.missing_newline,
    delimiter=self.delimiter,
  )
  if self.output.try_write_slice(output, 0, output.length()) {
    self.missing_newline = !space.terminated
    None
  } else {
    Some(output)
  }
}

///|
async fn Runtime::emit_space(self : Runtime, space : Space) -> Unit {
  if self.buffer_space(space) is Some(output) {
    self.output.write_slice(output, 0, output.length())
    self.missing_newline = !space.terminated
  }
}

///|
async fn Runtime::finish_line(self : Runtime) -> Unit {
  if self.missing_newline {
    self.output.write_bytes(Bytes::make(1, self.delimiter))
    self.missing_newline = false
  }
}

///|
async fn Runtime::text(self : Runtime, text : String) -> Unit {
  if text != "" {
    self.finish_line()
    if self.delimiter != b'\n' && text.has_suffix("\n") {
      self.emit_space(
        Space::from_text(text[:text.length() - 1].to_owned(), true),
      )
    } else {
      self.output.write_bytes(@bytere.bytes(text))
    }
  }
}

///|
async fn flush_append(
  queue : Array[String],
  runtime : Runtime,
  force~ : Bool = false,
) -> Unit {
  if queue.is_empty() && !force {
    return
  }
  runtime.finish_line()
  for text in queue {
    runtime.output.write_bytes(@bytere.bytes(text))
  }
  queue.clear()
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn execute(
  commands : Array[Command],
  input : Input,
  quiet : Bool,
  runtime : Runtime,
) -> Unit {
  // A pending write failure precedes a later script error. BlockWriter
  // consumes failed writes, so this cannot replay a partially sent prefix.
  try {
    errdefer runtime.output.flush()
    execute_cycles(commands, input, quiet, runtime)
    runtime.output.flush()
  } catch {
    error => raise @stream.transport_cause(error)
  }
}

///|
async fn execute_cycles(
  commands : Array[Command],
  input : Input,
  quiet : Bool,
  runtime : Runtime,
) -> Unit {
  let separator = if runtime.delimiter == b'\n' { "\n" } else { "\u0000" }
  let mut hold = Space::from_text("", true)
  let queue : Array[String] = []
  cycle~: for ;; {
    if !queue.is_empty() {
      flush_append(queue, runtime)
    }
    let line = match input.next_cached() {
      Some(line) => line
      None =>
        match input.next() {
          Some(line) => line
          None => break cycle~
        }
    }
    let mut pattern = Space::from_bytes(line.data, line.terminated)
    if runtime.trace is Some(trace) {
      trace.input(input, pattern)
    }
    let mut replaced = false
    let mut pc = 0
    let mut print_cycle = true
    while pc < commands.length() {
      let command = commands[pc]
      if runtime.trace is Some(trace) {
        trace.command(pc, command)
      }
      let selected = match command.first {
        None => !command.invert
        Some(first) => command.selected(first, input, pattern, runtime)
      }
      if !selected {
        pc = match command.action {
          Group(target) => target
          _ => pc + 1
        }
        continue
      }
      match command.action {
        Label(_) | EndGroup | Group(_) => ()
        Jump(target) => {
          pc = target
          continue
        }
        TestJump(target, positive) => {
          let jump = replaced == positive
          replaced = false
          if jump {
            pc = target
            continue
          }
        }
        Print => runtime.emit_space(pattern)
        List(width) =>
          runtime.list(pattern, width.unwrap_or(runtime.list_width))
        PrintFirst =>
          match pattern.text().find(separator) {
            Some(end) =>
              runtime.emit_space(
                Space::from_text(pattern.text()[:end].to_owned(), true),
              )
            None => runtime.emit_space(pattern)
          }
        Number =>
          runtime.emit_space(Space::from_text(input.number.to_string(), true))
        Filename =>
          runtime.emit_space(
            Space::from_text(@bytere.argument(input.path), true),
          )
        Clear => pattern = Space::from_text("", pattern.terminated)
        Delete => {
          print_cycle = false
          break
        }
        DeleteFirst =>
          match pattern.text().find(separator) {
            Some(end) => {
              pattern = Space::from_text(
                pattern.text()[end + 1:].to_owned(),
                pattern.terminated,
              )
              if runtime.trace is Some(trace) {
                trace.space(pattern)
              }
              pc = 0
              continue
            }
            None => continue cycle~
          }
        Quit(status, flush_cycle~) => {
          if flush_cycle {
            if !quiet {
              runtime.emit_space(pattern)
            }
            flush_append(queue, runtime, force=true)
          }
          runtime.quit_status = Some(status.unwrap_or(0) & 255)
          return
        }
        HoldCopy => hold = pattern
        HoldAppend => hold = hold.append(pattern, separator~)
        Get => pattern = hold
        GetAppend => pattern = pattern.append(hold, separator~)
        Exchange => {
          let previous = pattern
          pattern = hold
          hold = previous
        }
        Append(text) => queue.push(text)
        Insert(text) => runtime.text(text)
        Change(text) => {
          if !(command.range is Active(_)) {
            runtime.text(text)
          }
          print_cycle = false
          break
        }
        Next | Join => {
          let join = command.action is Join
          if !join && !quiet {
            runtime.emit_space(pattern)
          }
          if !input.has_next() {
            print_cycle = join && !runtime.posix_eof
            break
          }
          flush_append(queue, runtime)
          guard input.next() is Some(next) else {
            print_cycle = false
            break
          }
          let space = Space::from_bytes(next.data, next.terminated)
          pattern = if join { pattern.append(space, separator~) } else { space }
          replaced = false
        }
        Transliterate(table) => pattern = table.apply(pattern)
        Substitute(reference, replacement, global, occurrence, print) => {
          let prepared = reference.resolve(runtime)
          if reference is Previous {
            prepared.prepare_substitution(replacement)
          }
          // A byte rejection must not hide errors from an empty pattern.
          if !prepared.rejects(pattern) {
            let text = pattern.text()
            let registers = runtime.trace.map(_ => StringBuilder())
            let (value, changed) = @program.substitute(
              prepared.pattern,
              text,
              replacement,
              global,
              occurrence,
              registers?,
            )
            if registers is Some(report) && !report.is_empty() {
              runtime.output.write_bytes(@bytere.bytes(report.to_string()))
            }
            if changed {
              pattern = Space::from_text(value, pattern.terminated)
              replaced = true
              if print {
                runtime.emit_space(pattern)
              }
            }
          }
        }
      }
      if runtime.trace is Some(trace) {
        match command.action {
          HoldCopy | HoldAppend | Get => trace.space(hold, held=true)
          Exchange => {
            trace.space(pattern)
            trace.space(hold, held=true)
          }
          Next
          | Join
          | GetAppend
          | Clear
          | Transliterate(_)
          | Substitute(_, _, _, _, _) => trace.space(pattern)
          _ => ()
        }
      }
      pc += 1
    }
    if runtime.trace is Some(_) {
      runtime.output.write_bytes(b"END-OF-CYCLE:\n")
    }
    if print_cycle && !quiet {
      if runtime.buffer_space(pattern) is Some(output) {
        runtime.output.write_slice(output, 0, output.length())
        runtime.missing_newline = !pattern.terminated
      }
    }
  }
}
