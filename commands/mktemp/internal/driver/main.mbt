///|
priv suberror MktempError {
  MktempError(String)
}

///|
priv struct Template {
  prefix : String
  width : Int32
  suffix : String
}

///|
fn parse_template(
  template : String,
  suffix : String?,
) -> Template raise MktempError {
  let end = if suffix is Some(_) {
    if !template.has_suffix("X") {
      raise MktempError("with --suffix, template '\{template}' must end in X")
    }
    template.length()
  } else {
    let mut last = template.length()
    while last > 0 && template[last - 1] != 'X' {
      last -= 1
    }
    if last == 0 {
      template.length()
    } else {
      last
    }
  }
  let tail = suffix.unwrap_or(template[end:].to_owned())
  if tail.contains("/") || (@platform.is_windows() && tail.contains("\\")) {
    raise MktempError("invalid suffix '\{tail}', contains directory separator")
  }
  let mut first = end
  while first > 0 && template[first - 1] == 'X' {
    first -= 1
  }
  if end - first < 3 {
    raise MktempError("too few X's in template '\{template}'")
  }
  { prefix: template[:first].to_owned(), width: end - first, suffix: tail, }
}

///|
fn random_letters(length : Int32) -> String raise MktempError {
  let alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  let limit = 256 - 256 % alphabet.length()
  let output = StringBuilder()
  let mut count = 0
  while count < length {
    guard @env.rand(length - count) is Some(bytes) else {
      raise MktempError("secure random source is unavailable")
    }
    for byte in bytes {
      if byte.to_int() < limit {
        output.write_char(
          alphabet[byte.to_int() % alphabet.length()].unsafe_to_char(),
        )
        count += 1
      }
    }
  }
  output.to_string()
}

///|
fn Template::fill(self : Template) -> String raise MktempError {
  self.prefix + random_letters(self.width) + self.suffix
}

///|
fn creation_error(error : Error) -> String {
  match error {
    MktempError(message) => message
    @os_error.OSError(_) as error if error.is_ENOENT() =>
      "No such file or directory"
    @os_error.OSError(_) as error if error.is_ENOTDIR() => "Not a directory"
    @os_error.OSError(_) as error if error.is_EACCES() => "Permission denied"
    _ => error.to_string()
  }
}

///|
async fn create_unique(
  template : Template,
  directory : Bool,
  dry_run~ : Bool = false,
) -> String {
  // The shortest accepted template has three base-62 digits.
  for _ in 0..<(62 * 62 * 62) {
    let candidate = template.fill()
    if dry_run {
      let _ = @fs.kind(candidate, follow_symlink=false) catch {
        @os_error.OSError(_) as error if error.is_ENOENT() => return candidate
        error => raise error
      }
      continue
    }
    try {
      if directory {
        @fs.mkdir(candidate, permission=0o700)
      } else {
        let file = @fs.open(
          candidate,
          mode=WriteOnly,
          create_mode=CreateNew,
          permission=0o600,
        )
        file.close()
      }
    } catch {
      @os_error.OSError(_) as error if error.is_EEXIST() => continue
      error => raise error
    }
    return candidate
  }
  raise MktempError("File exists")
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(kind=MissingOptionValue, option~, ..) => {
      let description = if option == "tmpdir" {
        "option requires an argument -- 'p'"
      } else {
        "option '--suffix' requires an argument"
      }
      @stdio.stderr.write(
        "mktemp: \{description}\nTry 'mktemp --help' for more information.\n",
      )
      @env.exit(1)
      return
    }
    CliError(option~, message~, ..) => {
      @stdio.stderr.write("mktemp: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.write("mktemp \{MODULE_VERSION}\n")
    return
  }
  if parsed.operands.length() > 1 {
    @stdio.stderr.write(
      "mktemp: too many templates\nTry 'mktemp --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let template = parsed.operands.get(0).unwrap_or("tmp.XXXXXXXXXX")
  let spec = parse_template(template, parsed.last_value("suffix")) catch {
    MktempError(message) => {
      @stdio.stderr.write("mktemp: \{message}\n")
      @env.exit(1)
      return
    }
  }
  let legacy = parsed.contains("tmpdir-short-t")
  let destination = legacy ||
    parsed.contains("tmpdir") ||
    parsed.operands.is_empty()
  let with_suffix = template + parsed.last_value("suffix").unwrap_or("")
  if legacy &&
    (
      with_suffix.contains("/") ||
      (@platform.is_windows() && with_suffix.contains("\\"))
    ) {
    @stdio.stderr.write(
      "mktemp: invalid template, '\{with_suffix}', contains directory separator\n",
    )
    @env.exit(1)
    return
  }
  if destination && !legacy && @path.Path(template).is_absolute() {
    @stdio.stderr.write(
      "mktemp: invalid template, '\{with_suffix}'; with --tmpdir, it may not be absolute\n",
    )
    @env.exit(1)
    return
  }
  let spec = if destination {
    let environment = @env.get_env_var("TMPDIR").filter(s => !s.is_empty())
    let supplied = match parsed.occurrences.get("tmpdir") {
      Some([.., Some(dir)]) if !dir.is_empty() => Some(dir)
      _ => None
    }
    let directory = match (legacy, environment, supplied) {
      (true, Some(dir), _) | (_, _, Some(dir)) | (_, Some(dir), _) => dir
      _ => "/tmp"
    }
    let has_separator = directory.has_suffix("/") ||
      (@platform.is_windows() && directory.has_suffix("\\"))
    let prefix = directory +
      (if has_separator { "" } else { "/" }) +
      spec.prefix
    { ..spec, prefix, }
  } else {
    spec
  }
  let make_directory = parsed.contains("directory")
  let quiet = parsed.contains("quiet")
  let dry_run = parsed.contains("dry-run")
  let result = create_unique(spec, make_directory, dry_run~) catch {
    error => {
      if !quiet {
        let display_template = spec.prefix +
          "X".repeat(spec.width) +
          spec.suffix
        let kind = if make_directory { "directory" } else { "file" }
        @stdio.stderr.write(
          "mktemp: failed to create \{kind} via template '\{display_template}': \{creation_error(error)}\n",
        )
      }
      @env.exit(1)
      return
    }
  }
  @stdio.stdout.write(result + "\n") catch {
    error => {
      if !dry_run && make_directory {
        @fs.rmdir(result) catch {
          _ => ()
        }
      } else if !dry_run {
        @fs.remove(result) catch {
          _ => ()
        }
      }
      if !quiet {
        @stdio.stderr.write("mktemp: write error: \{creation_error(error)}\n")
      }
      @env.exit(1)
    }
  }
}
