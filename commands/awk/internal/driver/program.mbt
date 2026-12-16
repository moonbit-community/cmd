///|
async fn write_listing(path : String, text : String) -> Unit {
  let listing = if text.has_suffix("\n") { text } else { text + "\n" }
  if path == "-" {
    @stdio.stdout.text.write(listing)
  } else {
    @fs.write_text(path, listing, create_mode=CreateNew)
  }
}

///|
#derive(Eq)
priv enum SourceId {
  Stdin
  Identity(@local_fs.FileIdentity)
  Path(String)
}

///|
priv struct Program {
  encoding : @streams.Encoding
  directories : Array[String]
  seen : Array[(SourceId, Bool)]
  text : StringBuilder
}

///|
fn open_source(
  name : String,
  directories : Array[String],
) -> (String, @local_fs.File) raise {
  let explicit = name.contains("/") ||
    (@platform.is_windows() && (name.contains("\\") || name.contains(":")))
  // An exact name anywhere on AWKPATH wins over an earlier .awk fallback.
  for candidate in [name, name + ".awk"] {
    for dir in (if explicit { [""] } else { directories }) {
      let path = if dir.is_empty() { candidate } else { dir + "/" + candidate }
      let file = @local_fs.open(path, mode=ReadOnly) catch {
        @os_error.OsError(NotFound | NotDirectory, ..) => continue
        @os_error.OsError(AccessDenied, ..) =>
          raise Failure(
            "fatal: cannot open source file `\{name}' for reading: Permission denied",
          )
        err => raise err
      }
      return (path, file)
    }
  }
  raise Failure(
    "fatal: cannot open source file `\{name}' for reading: No such file or directory",
  )
}

///|
fn Program::register(
  self : Program,
  id : SourceId,
  name : String,
  as_include : Bool,
) -> Bool raise {
  for (previous, included) in self.seen {
    if previous == id {
      if included != as_include {
        raise Failure(
          "fatal: cannot include `\{name}' and use it as a program file",
        )
      }
      return !as_include
    }
  }
  self.seen.push((id, as_include))
  true
}

///|
async fn Program::read(
  self : Program,
  name : String,
  as_include : Bool,
) -> String? {
  let bytes = if name == "-" {
    guard self.register(Stdin, name, as_include) else { return None }
    @stdio.stdin.read_all()
  } else {
    let (path, file) = open_source(name, self.directories)
    defer file.close()
    let id = match file.identity() {
      Some(identity) => Identity(identity)
      None => Path(@fs.realpath(path))
    }
    guard self.register(id, name, as_include) else { return None }
    file.read_all()
  }
  Some(
    self.encoding.decode(bytes) catch {
      _ => raise Failure("invalid UTF-8 program: " + name)
    },
  )
}

///|
fn included_file(line : StringView) -> String? {
  let trimmed = line.trim_start()
  guard trimmed.has_prefix("@include") else { return None }
  let rest = trimmed[8:].trim_start()
  guard rest.has_prefix("\"") && rest[1:].split_once("\"") is Some((name, tail)) else {
    return None
  }
  let tail = tail.trim_start()
  guard tail.is_empty() || tail.has_prefix("#") || tail == ";" else {
    return None
  }
  Some(name.to_owned())
}

///|
async fn Program::append(self : Program, source : ProgramSource) -> Unit {
  let text = match source {
    Text(value) => self.encoding.argument(value)
    File(name) | Include(name) => {
      guard self.read(name, source is Include(_)) is Some(value) else { return }
      value
    }
  }
  if !text.contains("@include") {
    self.text.write_string(text)
    self.text.write_char('\n')
    return
  }
  for line in text.split("\n") {
    if included_file(line) is Some(name) {
      self.append(Include(self.encoding.path(name)))
    } else {
      self.text.write_view(line)
      self.text.write_char('\n')
    }
  }
}

///|
async fn load_program(
  sources : Array[ProgramSource],
  encoding : @streams.Encoding,
) -> String {
  let path = @env.get_env_var("AWKPATH").unwrap_or(".")
  let program : Program = {
    encoding,
    directories: path
    .split(if @platform.is_windows() { ";" } else { ":" })
    .map(s => s.to_owned())
    .collect(),
    seen: [],
    text: StringBuilder(),
  }
  for source in sources {
    program.append(source)
  }
  program.text.to_string()
}
