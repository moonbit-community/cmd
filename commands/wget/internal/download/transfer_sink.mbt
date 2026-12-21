///|
priv struct TransferSink {
  sink : OutputSink
  mut started : Bool
  mut committed : Int64
  mut write_uncertain : Bool
}

///|
async fn TransferSink::new(output : TransferOutput) -> TransferSink {
  {
    sink: open_sink(output),
    started: false,
    committed: 0L,
    write_uncertain: false,
  }
}

///|
async fn[T] TransferSink::with_scope(
  self : TransferSink,
  run : async () -> T,
) -> T {
  defer self.close()
  run()
}

///|
fn TransferSink::path(self : TransferSink) -> String? {
  self.sink.path()
}

///|
async fn TransferSink::start(
  self : TransferSink,
  observer : (async (TransferEvent) -> Unit)?,
  response_offset : Int64,
) -> Unit {
  if !self.started {
    self.started = true
    emit(observer, OutputStarted(path=self.path(), response_offset~))
  }
}

///|
async fn TransferSink::write(self : TransferSink, chunk : Bytes) -> Unit {
  errdefer {
    self.write_uncertain = true
  }
  self.sink.write(chunk)
  if !(self.sink is DiscardSink) {
    self.committed += chunk.length().to_int64()
  }
}

///|
fn TransferSink::close(self : TransferSink) -> Unit {
  self.sink.close()
}

///|
async fn TransferSink::cleanup_after_error(self : TransferSink) -> Unit {
  self.sink.cleanup_after_error()
}

///|
fn output_path(output : TransferOutput) -> String? {
  match output {
    FileOutput(path~, ..) => Some(path)
    StandardOutput | DiscardOutput | HeadersOnly => None
  }
}

///|
priv enum OutputSink {
  StdoutSink
  DiscardSink
  FileSink(String, @fs.File, Bool)
}

///|
async fn open_sink(output : TransferOutput) -> OutputSink {
  match output {
    StandardOutput => StdoutSink
    DiscardOutput | HeadersOnly => DiscardSink
    FileOutput(path~, mode~, remove_on_error~, ..) => {
      let opened = try {
        match mode {
          Truncate => (path, @fsops.open_output(path, CreateOrTruncate))
          Append => (path, @fsops.open_output(path, AppendOrCreate))
          Unique => open_unique_numbered_output(path)
          Exclusive => (path, @fsops.open_output(path, CreateNew))
          Replace(backups~) => {
            if @fs.exists(path) {
              guard @fs.kind(path, follow_symlink=false) is Regular else {
                raise transfer_error(
                  OutputFailure,
                  "cannot replace non-regular output",
                )
              }
              if backups > 0 {
                let mut last = 1
                while last < backups &&
                      @fs.exists(path + "." + last.to_string()) {
                  last += 1
                }
                for n = last; n > 1; n = n - 1 {
                  @fs.rename(
                    path + "." + (n - 1).to_string(),
                    path + "." + n.to_string(),
                    replace=true,
                  )
                }
                @fs.rename(path, path + ".1", replace=true)
              } else {
                @fs.remove(path)
              }
            }
            (path, @fsops.open_output(path, CreateNew))
          }
        }
      } catch {
        err =>
          raise transfer_error(
            OutputFailure,
            "cannot open output '\{path}': \{err}",
          )
      }
      FileSink(opened.0, opened.1, remove_on_error)
    }
  }
}

///|
fn OutputSink::path(self : OutputSink) -> String? {
  match self {
    FileSink(path, _, _) => Some(path)
    StdoutSink | DiscardSink => None
  }
}

///|
fn OutputSink::close(self : OutputSink) -> Unit {
  match self {
    FileSink(_, file, _) => file.close()
    StdoutSink | DiscardSink => ()
  }
}

///|
async fn OutputSink::write(self : OutputSink, chunk : Bytes) -> Unit {
  match self {
    StdoutSink =>
      @stdio.stdout.write(chunk) catch {
        err =>
          raise transfer_error(
            OutputFailure,
            "cannot write standard output: \{@stream.transport_cause(err)}",
          )
      }
    DiscardSink => ()
    FileSink(path, file, _) =>
      file.write(chunk) catch {
        err =>
          raise transfer_error(
            OutputFailure,
            "cannot write output '\{path}': \{@stream.transport_cause(err)}",
          )
      }
  }
}

///|
async fn OutputSink::cleanup_after_error(self : OutputSink) -> Unit {
  match self {
    FileSink(path, _, true) => @fsops.remove_file_if_exists(path)
    FileSink(_, _, false) | StdoutSink | DiscardSink => ()
  }
}

///|
pub fn safe_component(value : String) -> Bool {
  value != "" &&
  value != "." &&
  value != ".." &&
  !value.contains("/") &&
  !value.contains("\\") &&
  !value.contains("\u0000") &&
  (
    !@platform.is_windows() ||
    (!value.contains(":") && !value.has_suffix(".") && !value.has_suffix(" "))
  )
}

///|
fn sibling(path : String, name : String) -> String raise TransferError {
  guard safe_component(name) else {
    raise transfer_error(OutputFailure, "unsafe response file name")
  }
  match path.rev_find("/") {
    Some(index) => path[:index + 1].to_owned() + name
    None => name
  }
}

///|
fn response_output(
  output : TransferOutput,
  url : ParsedUrl,
  filename : String?,
  media_type : String?,
  options : Options,
) -> TransferOutput raise TransferError {
  guard output is FileOutput(path~, mode~, remove_on_error~, ..) &&
    (
      filename is Some(_) ||
      options.trust_server_names ||
      options.adjust_extension
    ) else {
    return output
  }
  let name = if filename is Some(name) {
    sibling(path, @fsops.basename(name))
  } else if options.trust_server_names {
    sibling(path, @netops.remote_name(url.to_url()))
  } else {
    path
  }
  let suffix = if options.adjust_extension {
    match
      media_type
      .unwrap_or("text/html")
      .split(";")
      .next()
      .unwrap()
      .trim()
      .to_lower() {
      "text/html" | "application/xhtml+xml" if !name
        .to_lower()
        .has_suffix(".htm") => ".html"
      "text/css" => ".css"
      _ => ""
    }
  } else {
    ""
  }
  FileOutput(
    path=if name.to_lower().has_suffix(suffix) { name } else { name + suffix },
    mode~,
    content_disposition=false,
    remove_on_error~,
  )
}
