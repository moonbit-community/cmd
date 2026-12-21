///|
fn output_block(args : ArrayView[String]) -> Bytes {
  let line = if args.is_empty() {
    b"y\n"
  } else {
    @utf8.encode(args.join(" ") + "\n")
  }
  line.repeat((8192 / line.length()).max(1))
}

///|
pub async fn run_main() -> Unit {
  let (flags, operands) = @args.parse_gnu_flags(
    @env.args()[1:],
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    stop=["help", "version"],
  ) catch {
    Failure(message) => {
      @stdio.stderr.text.write(
        "yes: \{message}\nTry 'yes --help' for more information.\n",
      )
      @env.exit(1)
      return
    }
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("yes \{MODULE_VERSION}\n")
    return
  }
  let block = output_block(operands)
  for ;; {
    @stdio.stdout.write(block) catch {
      // A closed downstream pipe ends the producer.
      _ => return
    }
  }
}
