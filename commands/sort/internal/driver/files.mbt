///|
async fn input_files(parsed : @args.ParsedArgs) -> Array[String] {
  guard parsed.last_value("files0-from") is Some(path) else {
    return if parsed.operands.is_empty() { ["-"] } else { parsed.operands }
  }
  if parsed.operands.get(0) is Some(extra) {
    raise @order.CliError(
      "sort: extra operand '\{extra}'\nfile operands cannot be combined with --files0-from\nTry 'sort --help' for more information.",
    )
  }
  async fn names(reader : &@io.BinaryReader) -> Array[String] {
    let scanner = @stream.LineScanner::from_binary(reader, delimiter=b'\x00')
    let result : Array[String] = []
    for ;; {
      let record = scanner.next() catch {
        _ =>
          raise @order.CliError("sort: cannot read file names from '\{path}'")
      }
      guard record is Some(record) else { break }
      let name = @utf8.decode(record.data, ignore_bom=false) catch {
        _ => raise @order.CliError("sort: file name is not valid UTF-8")
      }
      if name.is_empty() {
        raise @order.CliError(
          "sort: \{path}:\{result.length()+1}: invalid zero-length file name",
        )
      }
      if name == "-" {
        raise @order.CliError(
          "sort: when reading file names from standard input, no file name of '-' allowed",
        )
      }
      result.push(name)
    }
    guard !result.is_empty() else {
      raise @order.CliError("sort: no input from '\{path}'")
    }
    result
  }
  if path == "-" {
    return names(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(_) as err =>
      raise @order.CliError("sort: open failed: \{path}: " + os_message(err))
    err => raise err
  }
  defer file.close()
  names(file)
}
