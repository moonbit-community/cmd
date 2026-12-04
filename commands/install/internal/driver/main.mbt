///|
priv enum ParseAction {
  Help
  Version
  Invalid(String)
}

///|
fn usage(message : String) -> Failure {
  Failure(message + "\nTry 'install --help' for more information.")
}

///|
async fn report(path : String, error : Error) -> Unit {
  let message = match error {
    Failure(reason) => reason
    other => other.to_string()
  }
  @stdio.stderr.text.write(
    "install: " + (if path == "" { "" } else { path + ": " }) + message + "\n",
  )
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let mut mode = "755"
  let mut directory = false
  let mut leading = false
  let mut action = None
  let warnings = []
  let operands = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      match name {
        "help" => action = Some(Help)
        "version" => action = Some(Version)
        "directory" => directory = true
        "leading" => leading = true
        "mode" => mode = value.unwrap()
        "context" if value is Some(_) =>
          warnings.push(
            "warning: ignoring --context; it requires an SELinux-enabled kernel",
          )
        "preserve-context" =>
          warnings.push(
            "WARNING: ignoring --preserve-context; this kernel is not SELinux-enabled",
          )
        _ => ()
      }
      action is Some(_)
    },
  ) catch {
    @cli.CliError(message~, ..) => {
      action = Some(Invalid(message))
      []
    }
  }
  for warning in warnings {
    @stdio.stderr.text.write("install: " + warning + "\n")
  }
  match action {
    Some(Help) => {
      @stdio.stdout.text.write(metadata_help())
      return 0
    }
    Some(Version) => {
      @stdio.stdout.text.write("install \{MODULE_VERSION}\n")
      return 0
    }
    Some(Invalid(message)) => raise usage(message)
    None => ()
  }
  match operands {
    [] => raise usage("missing file operand")
    [source] if !directory =>
      raise usage(
        "missing destination file operand after " + @quoting.locale_word(source),
      )
    _ => ()
  }
  guard @platform.permission_mutation_supported() else {
    raise Failure("POSIX permission setting is unavailable on this host")
  }
  let permission = @copy.mode(mode) catch {
    Failure(_) => raise Failure("invalid mode " + @quoting.locale_word(mode))
    err => raise err
  }
  let mut status = 0
  if directory {
    for path in operands {
      @copy.directory(path, permission) catch {
        error => {
          report(path, error)
          status = 1
        }
      }
    }
  } else {
    let dest = operands.last().unwrap()
    let directory = @copy.destination_is_directory(dest)
    guard directory || operands.length() == 2 else {
      raise Failure("multiple sources require a destination directory")
    }
    for src in operands[:operands.length() - 1] {
      @copy.file(
        src,
        if directory {
          @fsops.destination_in(dest, src)
        } else {
          dest
        },
        permission,
        leading~,
      ) catch {
        error => {
          report(src, error)
          status = 1
        }
      }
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
