///|
priv struct FindOutputs {
  files : Array[OutputFile]
}

///|
priv struct OutputFile {
  path : String
  file : @xfs.File
  id : @xfs.FileIdentity?
  writer : @stream.BlockWriter
  mut failed : Bool
}

///|
priv struct FileSink(@xfs.File)

///|
impl @io.Writer for FileSink with fn write_once(self, bytes, offset~, len~) {
  self.0.write_once(bytes, offset~, len~)
}

///|
fn find_error_message(error : Error) -> String {
  match error {
    @os_error.OSError(_) as err => find_os_message(err)
    @file_error.OsError(NotFound, ..) => "No such file or directory"
    @file_error.OsError(NotDirectory, ..) => "Not a directory"
    @file_error.OsError(AccessDenied, ..) => "Permission denied"
    @file_error.OsError(_, raw_code~, ..) =>
      find_os_message(@os_error.OSError(raw_code, context="output"))
    @xfs.IOError(message) => message
    _ => error.to_string()
  }
}

///|
fn FindOutputs::open(
  self : FindOutputs,
  path : String,
) -> @expression.Output raise {
  match path {
    "/dev/stdout" => return Stdout
    "/dev/stderr" => return Stderr
    _ => ()
  }
  let file = @xfs.open(
    path,
    mode=WriteOnly,
    create_mode=CreateOrTruncate,
    permission=0o666,
  ) catch {
    err =>
      raise @expression.ParseError(
        @quoting.locale_word(path) + ": " + find_error_message(err),
      )
  }
  let id = file.identity() catch {
    err => {
      file.close()
      raise @expression.ParseError(
        @quoting.locale_word(path) + ": " + find_error_message(err),
      )
    }
  }
  for index, old in self.files {
    if (id is Some(identity) && old.id == Some(identity)) ||
      (id is None && old.path == path) {
      file.close()
      return File(index)
    }
  }
  let index = self.files.length()
  self.files.push({
    path,
    file,
    id,
    writer: @stream.BlockWriter::new(FileSink(file), size=8192),
    failed: false,
  })
  File(index)
}

///|
async fn OutputFile::report(self : OutputFile, error : Error) -> Unit {
  self.failed = true
  @stdio.stderr.write(
    "find: " +
    @quoting.locale_word(self.path) +
    ": " +
    find_error_message(error) +
    "\n",
  )
}

///|
async fn FindOutputs::finish(self : FindOutputs) -> Bool {
  let mut failed = false
  for out in self.files {
    defer out.file.close()
    if !out.failed {
      out.writer.flush() catch {
        err => out.report(err)
      }
    }
    if out.failed {
      failed = true
    }
  }
  failed
}
