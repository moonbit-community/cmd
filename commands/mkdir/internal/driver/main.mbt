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
  let directories = @cli.scan_gnu_options(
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
    @cli.CliError(message~, ..) => {
      action = Some(Invalid(message))
      []
    }
  }
  for i = 0; i < warnings; i = i + 1 {
    @stdio.stderr.write(
      "mkdir: warning: ignoring --context; it requires an SELinux/SMACK-enabled kernel\n",
    )
  }
  if action is Some(request) {
    match request {
      Help => @stdio.stdout.write(metadata_help())
      Version => @stdio.stdout.write("mkdir \{MODULE_VERSION}\n")
      Invalid(message) => {
        @stdio.stderr.write(
          "mkdir: \{message}\nTry 'mkdir --help' for more information.\n",
        )
        @env.exit(1)
      }
    }
    return
  }
  if directories.is_empty() {
    @stdio.stderr.write(
      "mkdir: missing operand\nTry 'mkdir --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let mut symbolic = false
  let creation_retains_sticky = match @async.platform {
    MacOS => false
    Linux | Windows => true
  }
  let permission = match mode {
    Some(value) =>
      octal_mode(value) catch {
        _ => {
          symbolic = true
          symbolic_mode(value, creation_retains_sticky~) catch {
            InvalidMode => {
              @stdio.stderr.write("mkdir: invalid mode '\{value}'\n")
              @env.exit(1)
              return
            }
            NeedsUmask => {
              @stdio.stderr.write(
                "mkdir: unsupported capability: symbolic mode requires process umask\n",
              )
              @env.exit(2)
              return
            }
          }
        }
      }
    None => 0o777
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
      @stdio.stderr.write("mkdir: unsupported capability: \{setter}\n")
      @env.exit(2)
      return
    }
  }
  let mut failed = false
  let mut unavailable = false
  for directory in directories {
    let created = try {
      if parents && directory_exists(directory) {
        false
      } else {
        if parents {
          create_parents(@fsops.dirname(directory), verbose)
        }
        @fs.mkdir(directory, permission~)
        if mode is Some(_) {
          @fs.chmod(directory, permission)
        }
        true
      }
    } catch {
      ParentPermissionUnavailable(path) => {
        @stdio.stderr.write(
          "mkdir: unsupported capability: parent permission adjustment for '\{path}'; created parents are retained\n",
        )
        unavailable = true
        false
      }
      err => {
        @stdio.stderr.write(
          "mkdir: cannot create directory '\{directory}': \{mkdir_error(err)}\n",
        )
        failed = true
        false
      }
    }
    if created && verbose {
      @stdio.stdout.write("mkdir: created directory '\{directory}'\n")
    }
  }
  if unavailable {
    @env.exit(2)
  } else if failed {
    @env.exit(1)
  }
}
