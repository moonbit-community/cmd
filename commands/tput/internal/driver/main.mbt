///|
priv struct Query {
  entry : @terminfo.Entry
  explicit_type : Bool
  verbose : Bool
  keep_scrollback : Bool
}

///|
async fn Query::execute(
  self : Query,
  words : ArrayView[String],
  batch~ : Bool,
) -> Int32 {
  let mut failures = 0
  for i = 0; i < words.length(); {
    let name = words[i]
    let args = words[i + 1:]
    let mut consumed = 0
    let bytes = try {
      if name == "clear" {
        @terminal.clear(self.entry, self.keep_scrollback)
      } else if !self.explicit_type && name is ("cols" | "lines") {
        self.dimension(name)
      } else {
        let raw = @terminal.capability(self.entry, name, [], self.explicit_type)
        if !args.is_empty() && self.entry.get_str(name) is Some(fmt) {
          let (expanded, used, expected) = @parameters.expand(fmt, name, args)
          if self.verbose && used != expected {
            let count = if used < expected { "missing" } else { "extra" }
            @stdio.stderr.text.write(
              "tput: " + count + " parameters for \"" + name + "\"\n",
            )
          }
          consumed = used
          expanded
        } else {
          raw
        }
      }
    } catch {
      @terminal.TerminalError(1, "") if batch => {
        failures += 1
        b""
      }
      error => raise error
    }
    @stdio.stdout.write(bytes)
    continue i + 1 + consumed
  }
  failures
}

///|
fn Query::dimension(self : Query, name : String) -> Bytes raise {
  let key = if name == "cols" { "COLUMNS" } else { "LINES" }
  if @env.get_env_var(key) is Some(raw) &&
    @parameters.number(raw, auto_base=true) is Some(n) &&
    n > 0L &&
    n <= 2147483647L {
    return @utf8.encode(n.to_string() + "\n")
  }
  for fd in [2, 1, 0] {
    @terminal.require_redirected(fd) catch {
      _ =>
        raise @terminal.TerminalError(
          4, "live terminal dimensions require an explicit -T database query",
        )
    }
  }
  let size = self.entry.get_num(name).unwrap_or(-1)
  let fallback = if name == "cols" { 80 } else { 24 }
  @utf8.encode((if size > 0 { size } else { fallback }).to_string() + "\n")
}

///|
fn batch_words(line : BytesView) -> Array[String] {
  let words = []
  let mut cursor = 0
  while cursor < line.length() && line[cursor] != b'\x00' {
    if line[cursor] is (b' ' | b'\t'..<=b'\r') {
      cursor += 1
      continue
    }
    let start = cursor
    while cursor < line.length() &&
          !(line[cursor] is (b'\x00' | b' ' | b'\t'..<=b'\r')) {
      cursor += 1
    }
    words.push(@utf8.decode_lossy(line[start:cursor]))
  }
  words
}

///|
async fn Query::batch(self : Query) -> Int32 {
  // The pinned ncurses reads 8191 bytes per fgets call. Each buffer is
  // tokenized independently, even when a logical line continues.
  let line = @buffer.Buffer()
  let mut failures = 0
  while @stdio.stdin.read() is Some(chunk) {
    let mut start = 0
    while start < chunk.length() {
      let available = (8191 - line.length()).min(chunk.length() - start)
      let part = chunk[start:start + available]
      let newline = part.find(b"\n")
      let take = newline.unwrap_or(available)
      line.write_bytesview(part[:take])
      if newline is Some(_) || line.length() == 8191 {
        failures += self.execute(batch_words(line.to_bytes()), batch=true)
        line.reset()
      }
      start += take + (if newline is Some(_) { 1 } else { 0 })
    }
  }
  if line.length() > 0 {
    failures += self.execute(batch_words(line.to_bytes()), batch=true)
  }
  if failures == 0 {
    0
  } else {
    (4 + failures) & 255
  }
}

///|
async fn run() -> Unit {
  let parsed = arguments(@env.args()[1:])
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("tput \{MODULE_VERSION}\n")
    return
  }
  if parsed.contains("curses-version") {
    @stdio.stdout.text.write("ncurses 6.4.20240113\n")
    return
  }
  let selected = parsed.last_value("terminal")
  if selected
    .unwrap_or_else(() => @env.get_env_var("TERM").unwrap_or(""))
    .is_empty() {
    raise @terminal.TerminalError(2, "No value for $TERM and no -T specified")
  }
  let entry = @terminal.lookup(selected) catch {
    @terminal.TerminalError(3, reason) as err => {
      if reason.has_prefix("unknown terminal '") {
        let name = selected.unwrap_or_else(() => {
          @env.get_env_var("TERM").unwrap_or("")
        })
        raise @terminal.TerminalError(3, "unknown terminal \"" + name + "\"")
      }
      raise err
    }
    err => raise err
  }
  let query : Query = {
    entry,
    explicit_type: selected is Some(_),
    verbose: parsed.contains("verbose"),
    keep_scrollback: parsed.contains("keep-scrollback"),
  }
  if parsed.contains("batch") {
    let code = query.batch()
    if code != 0 {
      @env.exit(code)
    }
  } else if parsed.operands.is_empty() {
    @stdio.stderr.text.write(usage_error())
    @env.exit(2)
  } else {
    ignore(query.execute(parsed.operands, batch=false))
  }
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @terminal.TerminalError(code, message) => {
      if !message.is_empty() {
        @stdio.stderr.text.write("tput: \{message}\n")
      }
      @env.exit(code)
    }
    @cli.CliError(kind~, option~, ..) => {
      let diagnostic = match kind {
        MissingOptionValue => "option requires an argument -- 'T'"
        _ =>
          "invalid option -- '" +
          (if option.length() == 1 { option } else { "-" }) +
          "'"
      }
      @stdio.stderr.text.write("tput: " + diagnostic + "\n" + usage_error())
      @env.exit(2)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("tput: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("tput: \{err}\n")
      @env.exit(1)
    }
  }
}
