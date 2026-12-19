///|
fn parse_style(
  parsed : @args.ParsedArgs,
  section : String,
  default_style : String,
) -> Style raise Failure {
  let styles = parsed.values(section + "-numbering")
  let mut style = Never
  for text in (if styles.is_empty() { [default_style] } else { styles }) {
    style = match text {
      ['a', ..] => All
      ['t', ..] => Nonempty
      ['n', ..] => Never
      ['p', .. pattern] => {
        let regex = @bytere.compile_posix(
          pattern.to_owned(),
          gnu_extensions=true,
        ) catch {
          error => raise Failure(error.gnu_message())
        }
        Matching(regex.record_matcher())
      }
      _ =>
        raise Failure(
          "invalid \{section} numbering style: '\{text}'\nTry 'nl --help' for more information.",
        )
    }
  }
  style
}

///|
fn format_number(number : Int32, width : Int32, format : String) -> String {
  let text = number.to_string()
  let padding = (width - text.length()).max(0)
  match format {
    "ln" => text + " ".repeat(padding)
    "rz" if number < 0 => "-" + "0".repeat(padding) + text[1:].to_owned()
    "rz" => "0".repeat(padding) + text
    _ => " ".repeat(padding) + text
  }
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn Numbering::process(
  self : Numbering,
  reader : &@io.BinaryReader,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  let output = @stream.BlockWriter::from_binary(writer)
  defer output.flush()
  let scanner = @stream.RecordReader::from_binary(reader)
  while scanner.next_batch() is Some(batch) {
    while self.buffer_batch(batch, output) is Some((record, numbered)) {
      output.write_slice(record, 0, record.length())
      if numbered {
        self.number += self.increment
      }
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.text.write("nl \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("nl: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let (header_style, body_style, footer_style) = (
    parse_style(parsed, "header", DEFAULT_HEADER_NUMBERING),
    parse_style(parsed, "body", DEFAULT_BODY_NUMBERING),
    parse_style(parsed, "footer", DEFAULT_FOOTER_NUMBERING),
  ) catch {
    Failure(message) => {
      @stdio.stderr.text.write("nl: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let width_text = parsed
    .last_value("number-width")
    .unwrap_or(DEFAULT_NUMBER_WIDTH)
  let width = @string.parse_int(width_text) catch { _ => 0 }
  if width < 1 {
    @stdio.stderr.text.write(
      "nl: invalid line number field width: '\{width_text}'\n",
    )
    @env.exit(1)
    return
  }
  let separator = parsed
    .last_value("number-separator")
    .unwrap_or(DEFAULT_NUMBER_SEPARATOR)
  let starting_text = parsed
    .last_value("starting-line-number")
    .unwrap_or(DEFAULT_STARTING_LINE_NUMBER)
  let starting_number = @string.parse_int(starting_text) catch {
    _ => {
      @stdio.stderr.text.write(
        "nl: invalid starting line number: '\{starting_text}'\n",
      )
      @env.exit(1)
      return
    }
  }
  let increment_text = parsed
    .last_value("line-increment")
    .unwrap_or(DEFAULT_LINE_INCREMENT)
  let increment = @string.parse_int(increment_text) catch {
    _ => {
      @stdio.stderr.text.write(
        "nl: invalid line number increment: '\{increment_text}'\n",
      )
      @env.exit(1)
      return
    }
  }
  let join_blank_text = parsed
    .last_value("join-blank-lines")
    .unwrap_or(DEFAULT_JOIN_BLANK_LINES)
  let join_blank_lines = @string.parse_int(join_blank_text) catch { _ => 0 }
  if join_blank_lines < 1 {
    @stdio.stderr.text.write(
      "nl: invalid blank-line group size: '\{join_blank_text}'\n",
    )
    @env.exit(1)
    return
  }
  let number_format = parsed
    .last_value("number-format")
    .unwrap_or(DEFAULT_NUMBER_FORMAT)
  if !(number_format is ("ln" | "rn" | "rz")) {
    @stdio.stderr.text.write(
      "nl: invalid line number format: '\{number_format}'\n",
    )
    @env.exit(1)
    return
  }
  let section_delimiter = match parsed.last_value("section-delimiter") {
    Some(value) if @utf8.encode(value).length() == 1 => value + ":"
    Some(value) => value
    None => "\\:"
  }
  let files = parsed.operands
  let sources = if files.is_empty() { ["-"] } else { files }
  let state = Numbering::new(
    header_style,
    body_style,
    footer_style,
    section_delimiter,
    width~,
    separator~,
    starting_number~,
    increment~,
    number_format~,
    join_blank_lines~,
    no_renumber=parsed.contains("no-renumber"),
  )
  let mut failed = false
  for path in sources {
    try {
      if path == "-" {
        state.process(@stdio.stdin)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        state.process(file)
      }
    } catch {
      err => {
        @stdio.stderr.text.write("nl: \{@stream.transport_cause(err)}\n")
        failed = true
        continue
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
