///|
// Curl's file-output commit boundary; independent of transport read sizes.
const CURL_OUTPUT_BLOCK_BYTES = 4096

///|
// libcurl delivers at most this many body bytes in one write callback.
const CURL_MAX_WRITE_SIZE = 16384

///|
priv struct TransferSink {
  output : TransferOutput
  filename : String?
  deferred_open : Bool
  buffered : Bool
  mut sink : OutputSink?
  mut started : Bool
  pending : Array[Byte]
  mut committed : Int64
  mut write_uncertain : Bool
}

///|
async fn TransferSink::new(
  output : TransferOutput,
  status : Int32,
  filename : String?,
  observer? : async (TransferEvent) -> Unit,
  opening_bytes? : Int32,
) -> TransferSink {
  let output = if status < 200 || status >= 400 {
    match output {
      FileOutput(path~, mode~, remove_on_error~, ..) =>
        FileOutput(path~, mode~, content_disposition=false, remove_on_error~)
      _ => output
    }
  } else {
    output
  }
  let buffered = output is FileOutput(..)
  let name_selected = output is FileOutput(content_disposition=true, ..) &&
    filename is Some(filename) &&
    filename != "" &&
    @fsops.basename(filename) != "." &&
    @fsops.basename(filename) != ".."
  let deferred_open = buffered && !name_selected
  {
    output,
    filename,
    deferred_open,
    buffered,
    sink: if deferred_open {
      None
    } else {
      Some(
        open_sink(
          output,
          filename,
          selected_name=name_selected,
          observer?,
          opening_bytes?,
        ),
      )
    },
    started: false,
    pending: [],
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
  match self.sink {
    Some(sink) => sink.path()
    None => None
  }
}

///|
async fn TransferSink::start(
  self : TransferSink,
  observer : (async (TransferEvent) -> Unit)?,
  response_offset : Int64,
  opening_bytes? : Int32,
) -> Unit {
  if !self.started {
    if self.sink is None {
      self.sink = Some(
        open_sink(self.output, self.filename, observer?, opening_bytes?),
      )
    }
    self.started = true
    emit(observer, OutputStarted(path=self.path(), response_offset~))
  }
}

///|
async fn TransferSink::write_header(
  self : TransferSink,
  raw : Bytes,
  observer : (async (TransferEvent) -> Unit)?,
) -> Unit {
  self.start(observer, 0L, opening_bytes=raw.length())
  self.flush()
  // Header and trailer bytes do not contribute to response body progress.
  self.sink.unwrap().write(raw)
}

///|
async fn TransferSink::write_now(self : TransferSink, chunk : Bytes) -> Unit {
  let sink = self.sink.unwrap()
  errdefer {
    self.write_uncertain = true
  }
  sink.write(chunk)
  if !(sink is DiscardSink) {
    self.committed += chunk.length().to_int64()
  }
}

///|
async fn TransferSink::flush(self : TransferSink) -> Unit {
  if !self.pending.is_empty() {
    let bytes = Bytes::from_array(self.pending)
    // A failed write may have effects; never replay that uncertain tail.
    self.pending.clear()
    self.write_now(bytes)
  }
}

///|
async fn TransferSink::write(self : TransferSink, chunk : Bytes) -> Unit {
  if !self.buffered {
    self.write_now(chunk)
    return
  }
  let mut position = 0
  while position < chunk.length() {
    let length = (CURL_OUTPUT_BLOCK_BYTES - self.pending.length()).min(
      chunk.length() - position,
    )
    for byte in chunk[position:position + length] {
      self.pending.push(byte)
    }
    position += length
    if self.pending.length() == CURL_OUTPUT_BLOCK_BYTES {
      self.flush()
    }
  }
}

///|
async fn TransferSink::flush_after_failure(self : TransferSink) -> Unit {
  if !self.write_uncertain {
    self.flush() catch {
      _ => ()
    }
  }
}

///|
fn TransferSink::close(self : TransferSink) -> Unit {
  if self.sink is Some(sink) {
    sink.close()
  }
}

///|
async fn TransferSink::cleanup_after_error(self : TransferSink) -> Unit {
  if self.sink is Some(sink) {
    sink.cleanup_after_error()
  }
}

///|
fn output_path(output : TransferOutput, filename : String?) -> String? {
  match output {
    FileOutput(path~, content_disposition=true, ..) if filename is Some(name) => {
      // Remote-name selection appends the URL basename to --output-dir with '/'.
      let prefix = path.rev_find("/").map(i => i + 1).unwrap_or(0)
      Some(path[:prefix].to_owned() + @fsops.basename(name))
    }
    FileOutput(path~, ..) => Some(path)
    StandardOutput | DiscardOutput => None
  }
}

///|
priv enum OutputSink {
  StdoutSink
  DiscardSink
  FileSink(String, @fs.File, Bool)
}

///|
async fn open_sink(
  output : TransferOutput,
  filename : String?,
  selected_name~ : Bool = false,
  observer? : async (TransferEvent) -> Unit,
  opening_bytes? : Int32,
) -> OutputSink {
  match output {
    StandardOutput => StdoutSink
    DiscardOutput => DiscardSink
    FileOutput(mode~, remove_on_error~, ..) => {
      let path = output_path(output, filename).unwrap()
      let opened = try {
        match mode {
          Numbered => open_numbered(path)
          Truncate | Append if selected_name =>
            Some((path, @fsops.open_output(path, CreateNew)))
          Truncate | Clobber =>
            Some((path, @fsops.open_output(path, CreateOrTruncate)))
          Append => Some((path, @fsops.open_output(path, AppendOrCreate)))
        }
      } catch {
        err => {
          let reason = match err {
            @os_error.OsError(AlreadyExists, ..) => "File exists"
            @os_error.OsError(NotFound, ..) => "No such file or directory"
            @os_error.OsError(NotDirectory, ..) => "Not a directory"
            @os_error.OsError(AccessDenied, ..) => "Permission denied"
            // EISDIR on the supported Linux and macOS hosts.
            @os_error.OsError(_, raw_code=21, ..) if !(@async.platform
              is Windows) => "Is a directory"
            @os_error.OsError(_, raw_code=code, ..) if (code, @async.platform)
              is ((36, Linux) | (63, MacOS) | (206, Windows)) =>
              "File name too long"
            _ => err.to_string()
          }
          emit(
            observer,
            OutputWarning("Failed to open the file \{path}: \{reason}"),
          )
          None
        }
      }
      guard opened is Some((chosen, file)) else {
        raise transfer_error(
          OutputFailure,
          match opening_bytes {
            Some(n) => "client returned ERROR on write of \{n} bytes"
            // A post-transfer open failure returns 23 with only its warning.
            None => ""
          },
        )
      }
      FileSink(chosen, file, remove_on_error)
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
