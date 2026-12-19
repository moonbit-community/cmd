///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("printenv \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("printenv: \{message}: '\{option}'\n")
      @env.exit(2)
      return
    }
  }
  let operands = parsed.operands
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let zero = parsed.contains("null")
  let separator = if zero { "\u0000" } else { "\n" }
  let environment = @env.get_env_vars()
  let mut missing = false
  if operands.is_empty() {
    for name, value in environment {
      @stdio.stdout.text.write("\{name}=\{value}\{separator}")
    }
  } else {
    for name in operands {
      match environment.get(name) {
        Some(value) => @stdio.stdout.text.write(value + separator)
        None => missing = true
      }
    }
  }
  if missing {
    @env.exit(1)
  }
}
