///|
fn valid_logical_path(path : String) -> Bool {
  path.has_prefix("/") && !path.split("/").any(part => part is ("." | ".."))
}

///|
pub async fn run_main() -> Unit {
  let argv = @env.args()[1:]
  if argv is ["--version"] {
    @stdio.stdout.text.write("pwd \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(argv, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("pwd: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if !parsed.operands.is_empty() {
    @stdio.stderr.text.write("pwd: ignoring non-option arguments\n")
  }
  let logical = match parsed.last_occurrence(["logical", "physical"]) {
    Some("logical") => true
    Some("physical") => false
    _ => @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  }
  guard @env.current_dir() is Some(current) else {
    @stdio.stderr.text.write("pwd: cannot determine current directory\n")
    @env.exit(1)
    return
  }
  let selected = if logical {
    match @env.get_env_var("PWD") {
      Some(path) if valid_logical_path(path) => {
        let resolved = Some(@fs.realpath(path)) catch { _ => None }
        if resolved is Some(dir) &&
          dir == (@fs.realpath(current) catch { _ => current }) {
          path
        } else {
          current
        }
      }
      _ => current
    }
  } else {
    @fs.realpath(current) catch {
      err => {
        @stdio.stderr.text.write("pwd: \{err}\n")
        @env.exit(1)
        return
      }
    }
  }
  @stdio.stdout.text.write(selected + "\n")
}
