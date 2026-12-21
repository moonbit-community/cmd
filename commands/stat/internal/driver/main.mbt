///|
async fn report(path : String, error : Error) -> Unit {
  let message = match error {
    Failure(reason) => reason
    @args.CliError::CliError(kind=UnknownOption, option~, message~) =>
      @args.with_help_hint("stat", "\{message}: \{option}")
    @args.CliError::CliError(option~, message~, ..) => message + ": " + option
    other => other.to_string()
  }
  @stdio.stderr.text.write(
    "stat: " + (if path == "" { "" } else { path + ": " }) + message + "\n",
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
    @stdio.stdout.text.write("stat \{MODULE_VERSION}\n")
    return 0
  }
  guard !parsed.operands.is_empty() else { raise Failure("missing operand") }
  if parsed.contains("file-system") {
    raise Failure("filesystem statistics are unavailable")
  }
  if parsed.last_value("cached") is Some(policy) && policy != "default" {
    if policy is ("always" | "never") {
      raise Failure(
        "the filesystem API cannot select an attribute-cache policy",
      )
    }
    raise Failure("invalid cache policy '" + policy + "'")
  }
  let selected = parsed
    .last_occurrence(["format", "printf"])
    .unwrap_or("format")
  guard parsed.last_value(selected) is Some(text) else {
    if parsed.contains("terse") {
      raise Failure(
        "terse output requires raw mode, inode, ownership and allocated blocks",
      )
    }
    raise Failure("choose --format for the supported stat fields")
  }
  let escapes = selected == "printf"
  let fields = @format.parse(text, escapes~)
  let mounts = @mountinfo.Table::new()
  let mut status = 0
  let follow = parsed.contains("dereference")
  for path in parsed.operands {
    let line = @format.render(fields, path, mounts~, follow~, warn=message => {
      @stdio.stderr.text.write("stat: warning: " + message + "\n")
    }) catch {
      error => {
        report(path, error)
        status = 1
        continue
      }
    }
    @stdio.stdout.write(line)
    if !escapes {
      @stdio.stdout.text.write("\n")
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
