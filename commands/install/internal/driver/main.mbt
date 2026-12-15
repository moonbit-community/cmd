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
  let flags : Set[String] = Set([])
  let mut target = None
  let mut backup_control = None
  let mut suffix = None
  let mut action = None
  let warnings = []
  let operands = @cli.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      flags.insert(name)
      match name {
        "help" => action = Some(Help)
        "version" => action = Some(Version)
        "backup-control" if value is Some(_) => backup_control = value
        "suffix" => suffix = value
        "target-directory" if target is Some(_) =>
          action = Some(
            Invalid(Failure("multiple target directories specified")),
          )
        "target-directory" => target = value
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
  let directory = flags.contains("directory")
  let leading = flags.contains("leading")
  let strip = flags.contains("strip")
  if directory && strip {
    raise Failure(
      "the strip option may not be used when installing a directory",
    )
  }
  if directory && target is Some(_) {
    raise Failure("target directory not allowed when installing a directory")
  }
  let backup = if flags.contains("backup") ||
    flags.contains("backup-control") ||
    suffix is Some(_) {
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
    no_target=flags.contains("no-target-directory"),
    leading~,
  )
  let permission = @filemode.creation(mode, directory~) catch {
    _ => raise Failure("invalid mode " + @quoting.locale_word(mode))
  }
  if flags.contains("strip-program") && !strip {
    @stdio.stderr.text.write(
      "install: WARNING: ignoring --strip-program option as -s option was not specified\n",
    )
  }
  let compare = flags.contains("compare")
  if compare && strip {
    raise usage("options --compare (-C) and --strip are mutually exclusive")
  }
  let special_mode = (permission.bits & 0o7000) != 0
  if compare && special_mode {
    @stdio.stderr.text.write(
      "install: the --compare (-C) option is ignored when you specify a mode with non-permission bits\n",
    )
  }
  // Reject unsupported attributes before -D can create parents or a backup
  // can displace an existing entry.
  if flags.contains("owner") || flags.contains("group") {
    raise Failure("setting file ownership is unavailable on this host")
  }
  if strip {
    raise Failure("stripping binary files is unavailable")
  }
  if flags.contains("preserve-timestamps") && !directory {
    raise Failure("preserving file timestamps is unavailable on this host")
  }
  guard @platform.permission_mutation_supported() else {
    raise Failure("POSIX permission setting is unavailable on this host")
  }
  let output : @copy.Output = if flags.contains("debug") {
    Debug
  } else if flags.contains("verbose") {
    Verbose
  } else {
    Quiet
  }
  let verbose = !(output is Quiet)
  let options : @copy.FileOptions = {
    permission: permission.bits,
    output,
    compare: compare && !special_mode,
    backup,
    suffix,
  }
  let mut status = 0
  match destination {
    Directories =>
      for path in sources {
        @copy.directory(
          path,
          permission.bits,
          existing_bits=permission.affected,
          verbose~,
        ) catch {
          error => {
            report(error)
            status = 1
          }
        }
      }
    File(dest) => {
      if leading {
        @copy.directory(@fsops.dirname(dest), 0o755, verbose~)
      }
      @copy.file(sources[0], dest, options)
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
        @copy.directory(dir, 0o755, verbose~)
      }
      let installed = if sources.length() > 1 { Some(Map([])) } else { None }
      for src in sources {
        @copy.file(src, @fsops.destination_in(dir, src), options, installed?) catch {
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
