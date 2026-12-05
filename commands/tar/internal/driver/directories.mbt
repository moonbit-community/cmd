///|
priv struct DirectoryStep {
  argument : DirectoryName
  original : String
  destination : String
  mut resolved : String?
}

///|
priv struct Directories(Array[DirectoryStep])

///|
priv enum DirectoryName {
  Path(String)
  BytePath(Bytes)
}

///|
fn directory_argument(arg : String) -> String {
  let mut stripped = arg[:]
  while stripped.has_prefix("./") {
    stripped = stripped[2:].trim_start(chars="/")
  }
  if stripped.is_empty() && !arg.is_empty() {
    "."
  } else {
    stripped.to_owned()
  }
}

///|
fn destination_prefix(path : String) -> String {
  if @path.sep == '\\' {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
}

///|
fn read_directory_name(
  raw : String,
  unquote~ : Bool,
  windows~ : Bool,
) -> DirectoryName {
  if windows &&
    (
      raw is ['A'..<='Z' | 'a'..<='z', ':', '/' | '\\', ..] ||
      raw.has_prefix("\\\\") ||
      raw.has_prefix("//") ||
      raw.has_prefix(".\\") ||
      raw.has_prefix("..\\")
    ) {
    return Path(directory_argument(raw))
  }
  let bytes = @ustar.command_name(raw, unquote~)
  Path(directory_argument(@utf8.decode(bytes, ignore_bom=false))) catch {
    _ => BytePath(bytes)
  }
}

///|
fn Directories::new(base : String) -> Directories {
  Directories([
    {
      argument: Path("."),
      original: ".",
      destination: destination_prefix(base),
      resolved: Some(base),
    },
  ])
}

///|
fn Directories::add(
  self : Directories,
  raw : String,
  create~ : Bool,
  unquote~ : Bool,
) -> Int32 {
  let original = directory_argument(raw)
  let previous = self.0.length() - 1
  if original == "." {
    return previous
  }
  let argument : DirectoryName = if create {
    Path(original)
  } else {
    read_directory_name(raw, unquote~, windows=@path.sep == '\\')
  }
  let name = match argument {
    Path(text) => text
    BytePath(_) => original
  }
  let destination = if @path.Path(name).is_absolute() {
    @path.Path(name)
  } else {
    @path.Path(self.0[previous].destination).join(Path(name))
  }
  self.0.push({
    argument,
    original,
    destination: destination_prefix(destination.normalize().to_string()),
    resolved: None,
  })
  self.0.length() - 1
}

///|
async fn Directories::open(
  self : Directories,
  index : Int32,
  quoting : NameQuoting,
  pending~ : Bool = false,
) -> String {
  let mut first = index
  while self.0[first].resolved is None {
    let step = self.0[first]
    let absolute = if pending && first == index {
      @path.Path(step.original).is_absolute()
    } else {
      step.argument is Path(name) && @path.Path(name).is_absolute()
    }
    if absolute {
      break
    }
    first -= 1
  }
  let mut base = ""
  for i in first..<=index {
    let step = self.0[i]
    if step.resolved is Some(existing) {
      base = existing
      continue
    }
    let arg = if pending && i == index {
      step.original
    } else {
      match step.argument {
        Path(name) => name
        BytePath(bytes) =>
          raise TarBytes(
            quoting.name(bytes, colon=true) +
            b": non-UTF-8 filenames require a byte-path filesystem API",
          )
      }
    }
    let source = if @path.Path(arg).is_absolute() || arg.is_empty() {
      arg
    } else {
      base + "/" + arg
    }
    let failure = try {
      if arg.is_empty() {
        Some("No such file or directory")
      } else if @fs.kind(source, follow_symlink=true) is Directory {
        base = @fs.realpath(source)
        step.resolved = Some(base)
        None
      } else {
        Some("Not a directory")
      }
    } catch {
      @os_error.OsError(NotFound, ..) =>
        Some(@pathresolve.missing_reason(source))
      @os_error.OsError(NotDirectory, ..) => Some("Not a directory")
      @os_error.OsError(AccessDenied, ..) => Some("Permission denied")
      error => Some(error.to_string())
    }
    if failure is Some(reason) {
      raise TarBytes(
        quoting.name(@utf8.encode(arg), colon=true) +
        @utf8.encode(
          ": Cannot open: " +
          reason +
          "\ntar: Error is not recoverable: exiting now",
        ),
      )
    }
  }
  base
}
