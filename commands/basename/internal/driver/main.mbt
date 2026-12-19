///|
fn base_name(path : String) -> StringView {
  let trimmed = path.trim_end(chars="/")
  if trimmed.is_empty() && !path.is_empty() {
    return "/"
  }
  match trimmed.rev_find("/") {
    Some(i) => trimmed[i + 1:]
    None => trimmed
  }
}

///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.text.write("basename \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("basename: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  let multiple = parsed.contains("multiple") || parsed.contains("suffix")
  let zero = parsed.contains("zero")
  let operands = parsed.operands
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if operands.is_empty() || (!multiple && operands.length() > 2) {
    @stdio.stderr.text.write("basename: missing or extra operand\n")
    @env.exit(1)
    return
  }
  let suffix = if multiple {
    parsed.last_value("suffix")
  } else {
    operands.get(1)
  }
  let count = if multiple { operands.length() } else { 1 }
  let separator = if zero { "\u0000" } else { "\n" }
  for index in 0..<count {
    let name = base_name(operands[index])
    let output = match suffix {
      Some(value) if name != value[:] =>
        name.strip_suffix(value).unwrap_or(name)
      _ => name
    }
    @stdio.stdout.text.write("\{output}\{separator}")
  }
}
