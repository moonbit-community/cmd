///|
priv enum ParseAction {
  Help
  Version
  Invalid(String)
}

///|
pub async fn run_main() -> Unit {
  let mut mode = None
  let mut parents = false
  let mut verbose = false
  let mut action = None
  let mut warnings = 0
  let directories = @args.scan_gnu_options(
    @env.args()[1:],
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      match name {
        "help" => action = Some(Help)
        "version" => action = Some(Version)
        "parents" => parents = true
        "verbose" => verbose = true
        "mode" => mode = value
        "context" if value is Some(_) => warnings += 1
        _ => ()
      }
      action is Some(_)
    },
  ) catch {
    CliError(message~, ..) => {
      action = Some(Invalid(message))
      []
    }
  }
  for _ in 0..<warnings {
    @stdio.stderr.text.write(
      "mkdir: warning: ignoring --context; it requires an SELinux/SMACK-enabled kernel\n",
    )
  }
  if action is Some(request) {
    match request {
      Help => @stdio.stdout.text.write(metadata_help())
      Version => @stdio.stdout.text.write("mkdir \{MODULE_VERSION}\n")
      Invalid(message) => {
        @stdio.stderr.text.write(
          "mkdir: \{message}\nTry 'mkdir --help' for more information.\n",
        )
        @env.exit(1)
      }
    }
    return
  }
  if directories.is_empty() {
    @stdio.stderr.text.write(
      "mkdir: missing operand\nTry 'mkdir --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let (permission, symbolic) = match mode {
    None => (0o777, false)
    Some(value) =>
      creation_mode(value) catch {
        InvalidMode => {
          @stdio.stderr.text.write("mkdir: invalid mode '\{value}'\n")
          @env.exit(1)
          return
        }
        NeedsUmask => {
          @stdio.stderr.text.write(
            "mkdir: unsupported capability: symbolic mode requires process umask\n",
          )
          @env.exit(2)
          return
        }
      }
  }
  if mode is Some(_) && !@platform.permission_mutation_supported() {
    for directory in directories {
      if parents && directory_exists(directory) {
        continue
      }
      let setter = if symbolic {
        "symbolic directory permission setter"
      } else {
        "directory permission setter"
      }
      @stdio.stderr.text.write("mkdir: unsupported capability: \{setter}\n")
      @env.exit(2)
      return
    }
    return
  }
  let mut status = 0
  for directory in directories {
    try {
      if parents {
        if directory_exists(directory) {
          continue
        }
        create_parents(@fsops.dirname(directory), verbose)
      }
      if !make_directory(directory, permission, parents~) {
        continue
      }
      if mode is Some(_) {
        @fs.chmod(directory, permission)
      }
      if verbose {
        @stdio.stdout.text.write("mkdir: created directory '\{directory}'\n")
      }
    } catch {
      ParentPermissionUnavailable(path) => {
        @stdio.stderr.text.write(
          "mkdir: unsupported capability: parent permission adjustment for '\{path}'; created parents are retained\n",
        )
        status = 2
      }
      err => {
        @stdio.stderr.text.write(
          "mkdir: cannot create directory '\{directory}': \{mkdir_error(err)}\n",
        )
        status = status.max(1)
      }
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
