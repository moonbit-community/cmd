///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("expr \{MODULE_VERSION}\n")
    return
  }
  if args is ["--help"] {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let args = if args.get(0) == Some("--") { args[1:] } else { args }
  let value = @expression.evaluate(args.map(@bytere.argument)) catch {
    @expression.EvalError(message) | @bytere.PatternError(message) => {
      @stdio.stderr.text.write("expr: \{message}\n")
      @env.exit(2)
      return
    }
    err => {
      @stdio.stderr.text.write("expr: \{err}\n")
      @env.exit(2)
      return
    }
  }
  @stdio.stdout.write(@bytere.bytes(value + "\n"))
  if !@expression.truth(value) {
    @env.exit(1)
  }
}
