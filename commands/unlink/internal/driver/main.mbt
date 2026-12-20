///|
async fn unlink_one(path : String) -> Unit {
  if @fs.kind(path, follow_symlink=false) is Directory {
    raise Failure("is a directory")
  }
  @xfs.remove_file(path)
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("unlink: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("unlink \{MODULE_VERSION}\n")
    return
  }
  let message = match parsed.operands {
    [] => "missing operand"
    [path] =>
      try {
        unlink_one(path)
        return
      } catch {
        err => {
          let reason = match err {
            Failure(reason) => reason
            _ => err.to_string()
          }
          "cannot unlink '\{path}': \{reason}"
        }
      }
    [_, extra, ..] => "extra operand '\{extra}'"
  }
  @stdio.stderr.text.write("unlink: \{message}\n")
  @env.exit(1)
}
