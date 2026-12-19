///|
fn dir_name(path : String) -> StringView {
  let trimmed = path.trim_end(chars="/")
  if trimmed.is_empty() {
    return if path.is_empty() { "." } else { "/" }
  }
  guard trimmed.rev_find("/") is Some(i) else { return "." }
  let directory = trimmed[:i].trim_end(chars="/")
  if directory.is_empty() {
    "/"
  } else {
    directory
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("dirname \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("dirname: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let operands = parsed.operands
  let zero = parsed.contains("zero")
  if operands.is_empty() {
    @stdio.stderr.text.write("dirname: missing operand\n")
    @env.exit(1)
    return
  }
  let separator = if zero { "\u0000" } else { "\n" }
  for path in operands {
    @stdio.stdout.text.write("\{dir_name(path)}\{separator}")
  }
}
