///|
priv enum ParseAction {
  Help
  Version
  Invalid(Failure)
}

///|
priv enum Destination {
  Directories
  File(String)
  IntoDirectory(String, create~ : Bool)
}

///|
fn usage(message : String) -> Failure {
  Failure(message + "\nTry 'install --help' for more information.")
}

///|
async fn report(error : Error) -> Unit {
  let message = match error {
    Failure(reason) => reason
    other => other.to_string()
  }
  @stdio.stderr.text.write("install: " + message + "\n")
}

///|
async fn select_destination(
  operands : Array[String],
  target : String?,
  directory~ : Bool,
  no_target~ : Bool,
  leading~ : Bool,
) -> (ArrayView[String], Destination) {
  match operands {
    [] => raise usage("missing file operand")
    [src] if !directory && target is None =>
      raise usage(
        "missing destination file operand after " +
        @quoting.shell_name(src, force=true),
      )
    _ => ()
  }
  if no_target {
    if target is Some(_) {
      raise Failure(
        "cannot combine --target-directory (-t) and --no-target-directory (-T)",
      )
    }
    if operands.get(2) is Some(extra) {
      raise usage("extra operand " + @quoting.shell_name(extra, force=true))
    }
  }
  if directory {
    return (operands[:], Directories)
  }
  let (sources, dest) = match target {
    Some(path) => (operands[:], path)
    None => (operands[:operands.length() - 1], operands.last().unwrap())
  }
  if no_target {
    return (sources, File(dest))
  }
  // An implicit two-operand destination can be a new file. An explicit
  // directory, or the last of three or more operands, must be a directory.
  let kind = if dest.is_empty() {
    Ok(None)
  } else {
    Ok(Some(@fs.kind(dest))) catch {
      @os_error.OsError(NotFound, ..) => Ok(None)
      err => Err(err)
    }
  }
  let reason = match kind {
    Ok(Some(Directory)) => return (sources, IntoDirectory(dest, create=false))
    Ok(Some(_)) => "Not a directory"
    Ok(None) => {
      if leading && target is Some(_) {
        return (sources, IntoDirectory(dest, create=true))
      }
      "No such file or directory"
    }
    Err(err) => @copy.error_text(err)
  }
  if target is Some(_) || sources.length() > 1 {
    let label = if target is Some(_) { "failed to access " } else { "target " }
    raise Failure(label + @quoting.shell_name(dest, force=true) + ": " + reason)
  }
  (sources, File(dest))
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let mut mode = "755"
  let mut directory = false
  let mut leading = false
  let mut target = None
  let mut no_target = false
  let mut verbose = false
  let mut backup_requested = false
  let mut backup_control = None
  let mut suffix = None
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
        "backup" | "backup-control" => {
          backup_requested = true
          if value is Some(_) {
            backup_control = value
          }
        }
        "suffix" => {
          backup_requested = true
          suffix = value
        }
        "leading" => leading = true
        "target-directory" if target is Some(_) =>
          action = Some(
            Invalid(Failure("multiple target directories specified")),
          )
        "target-directory" => target = value
        "no-target-directory" => no_target = true
        "verbose" => verbose = true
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
      action = Some(Invalid(usage(message)))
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
    Some(Invalid(error)) => raise error
    None => ()
  }
  if directory && target is Some(_) {
    raise Failure("target directory not allowed when installing a directory")
  }
  let backup = if backup_requested {
    @fsops.backup_control(backup_control) catch {
      @fsops.FsOpError(message) => raise usage(message)
    }
  } else {
    @fsops.NoBackup
  }
  let suffix = suffix.unwrap_or_else(() => {
    @env.get_env_var("SIMPLE_BACKUP_SUFFIX").unwrap_or("~")
  })
  // GNU accepts a single component with trailing slashes, but rejects an
  // absolute suffix or one that names another component.
  let suffix = if suffix.is_empty() ||
    suffix.has_prefix("/") ||
    suffix.trim_end(chars="/").contains("/") {
    "~"
  } else {
    suffix
  }
  let (sources, destination) = select_destination(
    operands,
    target,
    directory~,
    no_target~,
    leading~,
  )
  guard @platform.permission_mutation_supported() else {
    raise Failure("POSIX permission setting is unavailable on this host")
  }
  let permission = @copy.mode(mode) catch {
    Failure(_) => raise Failure("invalid mode " + @quoting.locale_word(mode))
    err => raise err
  }
  let mut status = 0
  match destination {
    Directories =>
      for path in sources {
        @copy.directory(path, permission, verbose~) catch {
          error => {
            report(error)
            status = 1
          }
        }
      }
    File(dest) => {
      if leading {
        @copy.directory(
          @fsops.dirname(dest),
          0o755,
          set_existing=false,
          verbose~,
        )
      }
      @copy.file(sources[0], dest, permission, verbose~, backup~, suffix~)
    }
    IntoDirectory(path, create~) => {
      let prefix = path.trim_end(chars="/")
      let dir = if prefix.is_empty() { path } else { prefix.to_owned() }
      if create {
        if dir.is_empty() {
          raise Failure(
            "cannot open " +
            @quoting.shell_name(@fsops.basename(sources[0]), force=true) +
            ": No such file or directory",
          )
        }
        @copy.directory(dir, 0o755, set_existing=false, verbose~)
      }
      let installed = if sources.length() > 1 { Some(Map([])) } else { None }
      for src in sources {
        @copy.file(
          src,
          @fsops.destination_in(dir, src),
          permission,
          verbose~,
          backup~,
          suffix~,
          installed?,
        ) catch {
          error => {
            report(error)
            status = 1
          }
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
      report(error)
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
