///|
pub(all) enum Mode {
  Encode(Int32)
  Decode(ignore_garbage~ : Bool)
}

///|
pub(all) suberror DecodeError {
  DecodeError(String)
}

///|
pub async fn run(
  command : String,
  args : ArrayView[String],
  specs : ArrayView[@args.OptionSpec],
  version~ : String,
  help~ : String,
  default_wrap~ : String,
  convert : async (&@io.BinaryReader, Mode) -> Unit,
) -> Int32 {
  if args is ["--version"] {
    @stdio.stdout.text.write("\{command} \{version}\n")
    return 0
  }
  let parsed = @args.parse(args, specs) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("\{command}: \{message}: '\{option}'\n")
      return 1
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(help)
    return 0
  }
  if parsed.operands.length() > 1 {
    @stdio.stderr.text.write(
      "\{command}: extra operand: '\{parsed.operands[1]}'\n",
    )
    return 1
  }
  let text = parsed.last_value("wrap").unwrap_or(default_wrap)
  let width = @string.parse_int(text) catch { _ => -1 }
  if width < 0 {
    @stdio.stderr.text.write("\{command}: invalid wrap size: '\{text}'\n")
    return 1
  }
  let mode : Mode = if parsed.contains("decode") {
    Decode(ignore_garbage=parsed.contains("ignore-garbage"))
  } else {
    Encode(width)
  }
  try {
    match parsed.operands {
      [] | ["-"] => convert(@stdio.stdin, mode)
      [path, ..] => {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        convert(file, mode)
      }
    }
    0
  } catch {
    DecodeError(message) => {
      @stdio.stderr.text.write(message + "\n")
      1
    }
    err => {
      @stdio.stderr.text.write("\{command}: \{@stream.transport_cause(err)}\n")
      1
    }
  }
}
