///|
async fn execute(parsed : @args.ParsedArgs, opts : Options) -> Unit {
  let path = parsed.operands.get(0).unwrap_or("-")
  let destination = parsed.operands.get(1).unwrap_or("-")
  let input = if path == "-" {
    None
  } else {
    Some(@fs.open(path, mode=ReadOnly))
  }
  defer (if input is Some(file) { file.close() })
  let target = if destination == "-" {
    None
  } else {
    Some(@fs.create(destination, allow_existing=false, permission=438)) catch {
      @os_error.OsError(AlreadyExists, ..) =>
        raise CliError(
          3, "xxd: existing output requires a public file-identity API",
        )
      error => raise CliError(3, "xxd: \{destination}: \{error}")
    }
  }
  defer (if target is Some(file) { file.close() })
  let output : Output = { file: target, position: 0L, }
  let reader : &@io.BinaryReader = match input {
    Some(file) => (file : &@io.BinaryReader)
    None => (@stdio.stdin : &@io.BinaryReader)
  }
  if opts.reverse {
    return reverse_stream(reader, output, opts)
  }
  let positioned = input.filter(file => file.kind() is (Regular | BlockDevice))
  let start = input_offset(positioned, opts.seek)
  if positioned is Some(file) {
    dump_stream(file.at(start), output, opts, start, path)
  } else {
    skip_bytes(reader, start)
    dump_stream(reader, output, opts, start, path)
  }
}

///|
fn parse_args(
  args : ArrayView[String],
) -> @args.ParsedArgs raise @args.CliError {
  let args = normalized_args(args)
  @args.parse(args[:], option_specs())
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("xxd \{MODULE_VERSION}\n")
    return
  }
  let parsed = parse_args(args) catch {
    CliError(kind=MissingOptionValue, option="color", ..) => {
      @stdio.stderr.text.write(metadata_help())
      @env.exit(1)
      return
    }
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("xxd: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("usage") {
    @stdio.stderr.text.write(metadata_help())
    @env.exit(1)
    return
  }
  if parsed.contains("vim-version") {
    @stdio.stderr.text.write("xxd \{MODULE_VERSION}\n")
    return
  }
  if parsed.operands.length() > 2 {
    @stdio.stderr.text.write("xxd: extra operand: '\{parsed.operands[2]}'\n")
    @env.exit(1)
    return
  }
  execute(parsed, options(parsed)) catch {
    Usage => {
      @stdio.stderr.text.write(metadata_help())
      @env.exit(1)
    }
    CliError(status, message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(status)
    }
    error => {
      @stdio.stderr.text.write("xxd: \{error}\n")
      @env.exit(2)
    }
  }
}
