///|
async fn report(path : String, error : Error) -> Unit {
  if error is @resize.SizeOverflow {
    @stdio.stderr.text.write(
      "truncate: overflow extending size of file " +
      @quoting.locale_quote(@utf8.encode(path)) +
      "\n",
    )
    return
  }
  let message = match error {
    Failure(reason) => reason
    @args.CliError::CliError(kind=UnknownOption, option~, message~) =>
      @args.with_help_hint("truncate", "\{message}: \{option}")
    @args.CliError::CliError(option~, message~, ..) => message + ": " + option
    other => other.to_string()
  }
  @stdio.stderr.text.write(
    "truncate: " + (if path == "" { "" } else { path + ": " }) + message + "\n",
  )
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let parsed = @args.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("truncate \{MODULE_VERSION}\n")
    return 0
  }
  let mut requested = None
  for raw in parsed.values("size") {
    requested = Some(@resize.parse(raw, previous?=requested))
  }
  let reference = parsed.last_value("reference")
  let blocks = parsed.contains("io-blocks")
  if reference is None && requested is None {
    raise Failure(
      "you must specify either '--size' or '--reference'" + @resize.USAGE_HINT,
    )
  }
  if reference is Some(_) && requested is Some(Exact(_)) {
    raise Failure(
      "you must specify a relative '--size' with '--reference'" +
      @resize.USAGE_HINT,
    )
  }
  if blocks && requested is None {
    raise Failure(
      "'--io-blocks' was specified but '--size' was not" + @resize.USAGE_HINT,
    )
  }
  guard !parsed.operands.is_empty() else {
    raise Failure("missing file operand" + @resize.USAGE_HINT)
  }
  let base = match reference {
    Some(path) => Some(@resize.reference_size(path))
    None => None
  }
  let size = requested.unwrap_or(Add(0L))
  let no_create = parsed.contains("no-create")
  let mut status = 0
  for path in parsed.operands {
    @resize.apply(size, path, no_create~, io_blocks=blocks, reference?=base) catch {
      error => {
        report(path, error)
        status = 1
      }
    }
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:]) catch {
    error => {
      report("", error)
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
