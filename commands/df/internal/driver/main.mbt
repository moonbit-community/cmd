///|
async fn run(args : ArrayView[String]) -> Unit {
  let parsed = @args.parse(args, option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("df \{MODULE_VERSION}\n")
    return
  }
  for value in parsed.values("block-size") {
    ignore(@blocksize.parse(value, option="--block-size"))
  }
  if parsed.last_occurrence(["sync", "no-sync"]) == Some("sync") {
    raise Failure("global filesystem synchronization is unavailable")
  }
  let included = parsed.values("type")
  let exclude = parsed.values("exclude-type")
  for kind in included {
    if exclude.contains(kind) {
      raise Failure("file system type '\{kind}' both selected and excluded")
    }
  }
  guard parsed.contains("output") else {
    raise Failure(
      "capacity fields are unavailable; select --output=source,fstype,target,file",
    )
  }
  for name in ["portability", "print-type", "inodes"] {
    if parsed.contains(name) {
      raise Failure("--output and --\{name} are mutually exclusive")
    }
  }
  @stdio.stdout.text.write(
    @mounts.table(
      @mounts.columns(parsed.values("output").join(",")),
      parsed.operands,
      included~,
      exclude~,
      all=parsed.contains("all"),
      local_only=parsed.contains("local"),
      total=parsed.contains("total"),
    ),
  )
}

///|
pub async fn run_main() -> Unit {
  let message = try run(@env.args()[1:]) catch {
    Failure(reason) => reason
    @args.CliError::CliError(kind=UnknownOption, option~, message~) =>
      @args.with_help_hint("df", "\{message}: \{option}")
    @args.CliError::CliError(option~, message~, ..) => message + ": " + option
    error => error.to_string()
  } noraise {
    _ => return
  }
  @stdio.stderr.text.write("df: " + message + "\n")
  @env.exit(1)
}
