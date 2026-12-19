///|
async fn program(parsed : @args.ParsedArgs) -> @format.Program {
  let entries : Array[@format.Entry] = []
  let mut colors = false
  if parsed.occurrences.get("color") is Some(modes) {
    for mode in modes {
      let value = mode.unwrap_or("auto")
      match value {
        "always" => colors = true
        "auto" | "never" => colors = false
        _ => raise HexdumpError("unsupported color mode: '\{value}'")
      }
    }
  }
  let formats = parsed.values("format")
  let files = parsed.values("format-file")
  let mut format_index = 0
  let mut file_index = 0
  for name in parsed.order {
    match name {
      "one-byte-octal"
      | "one-byte-char"
      | "canonical"
      | "two-bytes-decimal"
      | "two-bytes-octal"
      | "two-bytes-hex"
      | "one-byte-hex" => entries.push(Builtin(name))
      "format" => {
        let source = formats[format_index]
        entries.push(
          Custom(@format.compile_format(@utf8.encode(source)[:], colors)),
        )
        format_index += 1
      }
      "format-file" => {
        let file = files[file_index]
        let bytes = @fs.read_binary(file)
        for format in @format.compile_lines(bytes, colors) {
          entries.push(Custom(format))
        }
        file_index += 1
      }
      _ => ()
    }
  }
  if entries.is_empty() {
    entries.push(Builtin("default"))
  }
  @format.finish_program(entries)
}
