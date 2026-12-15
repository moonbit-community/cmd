///|
async fn list_io_error(
  path : String,
  action : String,
  error : Error,
  quoting : NameQuoting,
) -> TarUsage noraise {
  let reason = match error {
    @os_error.OsError(NotFound, ..) => @pathresolve.missing_reason(path)
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    _ => error.to_string()
  }
  list_error(path, action, reason, quoting)
}

///|
fn list_error(
  path : String,
  action : String,
  reason : String,
  quoting : NameQuoting,
) -> TarUsage {
  TarBytes(
    quoting.name(@utf8.encode(path), colon=true) +
    @utf8.encode(
      ": Cannot " +
      action +
      ": " +
      reason +
      "\ntar: Error is not recoverable: exiting now",
    ),
  )
}

///|
priv enum ListFile {
  Disk(@fs.FileKind)
  Planned(@archivefs.Content)
}

///|
async fn MemberOptions::read_exclusions(
  self : MemberOptions,
  set : @fswalk.Exclusions,
  raw : Bytes,
) -> Unit {
  let path = self.filename(raw)
  let insensitive = self.options.insensitive
  let wildcards = self.options.wildcards != Disabled
  let match_slash = self.options.match_slash
  set.read_file(path, insensitive~, wildcards~, match_slash~) catch {
    @fswalk.ExcludeFileError(reason) => {
      let message = if reason == "No such file or directory" {
        match self.planned_path(path) {
          Found(_, Regular(data)) => {
            let reader = @io.MemoryReader(writer => writer.write(data))
            defer reader.close()
            set.read_patterns(reader, insensitive~, wildcards~, match_slash~)
            return
          }
          Found(_, Directory) => "Is a directory"
          FileParent => "Not a directory"
          _ => reason
        }
      } else {
        reason
      }
      raise TarBytes(
        self.quoting.name(raw, colon=true) +
        @utf8.encode(
          ": " + message + "\ntar: Error is not recoverable: exiting now",
        ),
      )
    }
  }
}

///|
async fn MemberOptions::read_list(
  self : MemberOptions,
  path : String,
  origin : String?,
) -> Unit {
  if path == "-" {
    if self.stdin_owner is Some(owner) {
      raise TarBytes(
        @utf8.encode(
          "Options '" +
          owner +
          "' and '-T' both want standard input\nTry 'tar --help' or 'tar --usage' for more information.",
        ),
      )
    }
    self.stdin_owner = Some("-T")
    self.read_names(@stdio.stdin, path)
    return
  }
  let raw = @utf8.encode(path)
  if path.is_empty() {
    raise TarBytes(
      self.quoting.name(raw, colon=true) +
      b": Cannot stat: No such file or directory\ntar: Error is not recoverable: exiting now",
    )
  }
  let (id, source_file) : (ListIdentity, ListFile) = try {
    let kind = @fs.kind(path, follow_symlink=true)
    let id = match @xfs.identity(path) {
      Some(id) => Physical(id)
      None => Canonical(@fs.realpath(path))
    }
    (id, Disk(kind))
  } catch {
    @os_error.OsError(NotFound, ..) as error =>
      match self.planned_path(path) {
        Found(key, content) => (Canonical(key), Planned(content))
        FileParent =>
          raise list_error(path, "stat", "Not a directory", self.quoting)
        Missing => raise list_io_error(path, "stat", error, self.quoting)
      }
    error => raise list_io_error(path, "stat", error, self.quoting)
  }
  let source = origin.unwrap_or("command line")
  if self.seen.iter().find_first(previous => previous.0 == id)
    is Some((_, previous)) {
    self.notice(
      self.quoting.name(raw, colon=true) +
      @utf8.encode(
        ": file list requested from " +
        source +
        " already read from " +
        previous,
      ),
      failed=true,
    )
    return
  }
  self.seen.push((id, source))
  match source_file {
    Disk(Directory) | Planned(Directory) => ()
    Disk(_) => {
      let file = @fs.open(path, mode=ReadOnly) catch {
        error => raise list_io_error(path, "open", error, self.quoting)
      }
      defer file.close()
      self.read_names(file, path)
    }
    Planned(Regular(data)) => {
      let reader = @io.MemoryReader(writer => writer.write(data))
      defer reader.close()
      self.read_names(reader, path)
    }
    Planned(HardLink(_) | Special) =>
      raise @archivefs.ArchiveError("unsupported archive member type: " + path)
  }
}

///|
async fn MemberOptions::read_names(
  self : MemberOptions,
  reader : &@io.BinaryReader,
  path : String,
) -> Unit {
  let mut nul = self.nul
  let verbatim = self.verbatim
  let mut partial = Buffer()
  let mut line = 1
  while reader.read() is Some(chunk) {
    let mut start = 0
    for i, byte in chunk {
      if byte != 0 && (nul || byte != b'\n') {
        continue
      }
      let autodetected = !nul && byte == 0
      if autodetected {
        nul = true
        if self.warnings.filename_with_nuls {
          self.notice(
            self.quoting.name(@utf8.encode(path), colon=true) +
            b": file name read contains nul character",
          )
        }
      }
      partial.write_bytesview(chunk[start:i])
      let name = partial.to_bytes()
      if !name.is_empty() || autodetected {
        self.list_name(name, path, line, verbatim~)
      }
      partial = Buffer()
      start = i + 1
      line += 1
    }
    partial.write_bytesview(chunk[start:])
  }
  let last = partial.to_bytes()
  if !last.is_empty() {
    self.list_name(last, path, line, verbatim~)
  }
}

///|
let list_options : Array[@cli.OptionSpec] = option_specs().filter(spec => {
  member_option(spec.name) || spec.name == "help"
})

///|
async fn MemberOptions::list_name(
  self : MemberOptions,
  raw : Bytes,
  path : String,
  line : Int32,
  verbatim~ : Bool,
) -> Unit {
  let name = if !verbatim && self.unquote {
    @ustar.unquote_name(raw)
  } else {
    raw
  }
  if !verbatim {
    let mut start = 0
    while start < name.length() && name[start] is (b' ' | 9..<=13) {
      start += 1
    }
    if name.get(start) == Some(b'-') {
      let words = list_option_words(name[start:])
      let args : Array[MemberArgument] = []
      let mut positional = false
      let invalid = try {
        ignore(
          @cli.scan_gnu_options(
            words,
            list_options,
            posix=false,
            on_operand=_ => positional = true,
            (key, value) => {
              if key != "help" {
                args.push(Option(key, value.map(list_word_bytes)))
              }
              false
            },
          ),
        )
        false
      } catch {
        @cli.CliError(..) => true
      }
      self.consume(args, Some(path))
      if invalid {
        self.notice(
          @utf8.encode(path + ":" + line.to_string() + ": unrecognized option"),
          failed=true,
        )
      }
      if positional {
        raise TarBytes(
          b"unhandled positional option 0\ntar: Error is not recoverable: exiting now",
        )
      }
      return
    }
  }
  self.add(@ustar.chop_slashes(name))
}

///|
/// GNU option names are ASCII. A one-byte-to-one-character view lets the
/// option scanner split long and attached short values without losing bytes.
fn list_word_bytes(word : String) -> Bytes {
  let out = Buffer(capacity=word.length())
  for c in word {
    out.write_byte(c.to_int().to_byte())
  }
  out.to_bytes()
}

///|
fn list_option_words(text : BytesView) -> Array[String] raise {
  let result = []
  let mut word = StringBuilder()
  let mut quote : Byte? = None
  let mut started = false
  for i = 0; i < text.length(); {
    let c = text[i]
    if quote is None && c is (b' ' | b'\t' | b'\n') {
      if started {
        result.push(word.to_string())
        word = StringBuilder()
        started = false
      }
      continue i + 1
    }
    started = true
    if quote == Some(c) {
      quote = None
      continue i + 1
    }
    if quote is None && c is (b'\'' | b'"') {
      quote = Some(c)
      continue i + 1
    }
    if c == b'\\' && quote != Some(b'\'') && text.get(i + 1) is Some(n) {
      let byte : Byte = match n {
        b'a' => 7
        b'b' => 8
        b't' => 9
        b'n' => 10
        b'v' => 11
        b'f' => 12
        b'r' => 13
        _ => n
      }
      word.write_char(byte.to_char())
      continue i + 2
    }
    word.write_char(c.to_char())
    continue i + 1
  }
  if quote is Some(_) {
    raise TarBytes(
      b"cannot split string '" +
      text.to_owned() +
      b"': missing closing quote\ntar: Error is not recoverable: exiting now",
    )
  }
  if started {
    result.push(word.to_string())
  }
  result
}
