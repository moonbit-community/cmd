///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv.length() == 1 && argv[0] == "--version" {
    @stdio.stdout.text.write("printf \{MODULE_VERSION}\n")
    return
  }
  if argv.length() > 0 && argv[0] == "--help" {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let operands = if argv.length() > 0 && argv[0] == "--" {
    argv[1:]
  } else {
    argv
  }
  if operands.is_empty() {
    @stdio.stderr.text.write(
      "printf: missing operand\nTry 'printf --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let format = operands[0]
  let ctx = @format.render(format, operands[1:])
  @stdio.stdout.write(ctx.out)
  for msg in ctx.messages {
    @stdio.stderr.text.write(msg + "\n")
  }
  if ctx.exit_error {
    @env.exit(1)
  }
}
