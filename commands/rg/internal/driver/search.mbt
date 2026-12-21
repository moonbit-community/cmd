///|
priv enum Origin {
  Stdin
  Operand
  Discovered
}

///|
priv struct Haystack {
  path : String
  origin : Origin
}

///|
async fn select_haystack(
  result : Result[@ignore.DirEntry, @ignore.IgnoreError],
  strip_dot_prefix~ : Bool,
) -> Haystack? {
  let entry = match result {
    Ok(entry) => entry
    Err(err) => {
      err_message(err.to_string())
      return None
    }
  }
  if entry.error() is Some(err) {
    ignore_message(err.to_string())
  }
  let path = entry.path()
  let origin : Origin = if entry.is_stdin() {
    Stdin
  } else {
    let kind = entry.file_type()
    if kind is Some(Dir) ||
      (kind is Some(_) && entry.path_is_symlink() && is_dir_path(path)) {
      return None
    }
    if entry.depth() == 0 {
      Operand
    } else if kind is Some(File) {
      Discovered
    } else {
      log_debug(
        "rg::haystack",
        "ignoring \{path}: failed to pass haystack filter",
      )
      return None
    }
  }
  let path = if strip_dot_prefix && path.has_prefix("./") {
    path[2:].trim_start(chars="/").to_owned()
  } else {
    path
  }
  Some({ path, origin, })
}

///|
/// A reader over a `sys.File`.
priv struct FileReader {
  file : @sys.File
}

///|
impl @searcher.Reader for FileReader with fn read(self, buf, start, len) {
  self.file.read(buf, start, len)
}

///|
priv struct GzipInput {
  decoder : @gzip.StreamDecoder[@binary_fs.File]
}

///|
impl @searcher.Reader for GzipInput with fn read(self, buf, start, len) {
  self.decoder.read_into(buf.mut_view(start~, end=start + len)) catch {
    err => raise @sys.from_error(@stream.transport_cause(err))
  }
}

///|
/// A reader over stdin.
priv struct StdinReader {}

///|
impl @searcher.Reader for StdinReader with fn read(_self, buf, start, len) {
  @sys.read_fd(0, buf, start, len)
}

///|
/// A reader over a command's output.
priv struct CommandOutputReader {
  rdr : @cli.CommandReader
}

///|
impl @searcher.Reader for CommandOutputReader with fn read(
  self,
  buf,
  start,
  len,
) {
  self.rdr.read(buf, start, len)
}

///|
/// The result of searching a single haystack.
priv struct SearchResult {
  has_match : Bool
  stats : @printer.Stats?
}

///|
/// Manages the interaction between the matcher, searcher and printer for a
/// single haystack, including user-specified preprocessors.
priv struct SearchWorker {
  preprocessor : String?
  search_zip : Bool
  preprocessor_globs : @ignore.Override
  binary : BinaryDetectionPair
  matcher : SearchMatcher
  searcher : @searcher.Searcher
  printer : Printer
  buffer_file_reads : Bool
  mut file_read_storage : FixedArray[Byte]?
}

///|
fn ExecutionPlan::search_worker(
  self : ExecutionPlan,
  matcher : SearchMatcher,
  searcher : @searcher.Searcher,
  printer : Printer,
) -> SearchWorker {
  {
    preprocessor: self.input.pre,
    search_zip: self.input.search_zip,
    preprocessor_globs: self.input.pre_globs,
    binary: self.search.binary,
    matcher,
    searcher,
    printer,
    buffer_file_reads: self.buffer_file_reads(),
    file_read_storage: None,
  }
}

///|
async fn SearchWorker::search(
  self : SearchWorker,
  haystack : Haystack,
) -> SearchResult {
  let path = haystack.path
  self.searcher.set_binary_detection(
    if haystack.origin is Discovered {
      self.binary.implicit
    } else {
      self.binary.explicit
    },
  )
  if haystack.origin is Stdin {
    self.search_reader(path, StdinReader::{ })
  } else if self.preprocessor is Some(bin) &&
    (
      self.preprocessor_globs.is_empty() ||
      !self.preprocessor_globs.matched(path, false).is_ignore()
    ) {
    self.search_preprocessor(path, bin)
  } else if self.search_zip &&
    (path.has_suffix(".gz") || path.has_suffix(".tgz")) {
    let file = @binary_fs.open(path, mode=ReadOnly) catch {
      err => raise @sys.from_error(err)
    }
    defer file.close()
    self.search_reader(path, GzipInput::{
      decoder: @gzip.StreamDecoder(file, multistream=true),
    })
  } else if self.search_zip &&
    [
      ".bz2", ".tbz2", ".xz", ".txz", ".lz4", ".lzma", ".br", ".zst", ".zstd", ".Z",
    ].any(s => path.has_suffix(s)) {
    raise RgError("no built-in decoder for this compressed file format")
  } else {
    self.search_path(path)
  }
}

///|
async fn SearchWorker::search_preprocessor(
  self : SearchWorker,
  path : String,
  bin : String,
) -> SearchResult {
  let cmd_desc = "\"\{bin}\" \"\{path}\""
  let rdr = @cli.CommandReader::new(bin, [path], stdin_path=path) catch {
    e =>
      raise RgError("preprocessor command could not start: '\{cmd_desc}': \{e}")
  }
  errdefer (rdr.close() catch { _ => () })
  let result = self.search_reader(path, CommandOutputReader::{ rdr, }) catch {
    e =>
      raise RgError(
        "preprocessor command failed: '\{cmd_desc}': \{error_message(e)}",
      )
  }
  rdr.close() catch {
    e => raise RgError(e.to_string())
  }
  result
}

///|
async fn SearchWorker::search_path(
  self : SearchWorker,
  path : String,
) -> SearchResult {
  let file = @sys.File::open(path)
  defer file.close()
  let reader = FileReader::{ file, }
  if self.buffer_file_reads && file.is_regular() {
    let storage = match self.file_read_storage {
      Some(storage) => storage
      None => {
        let storage = FixedArray::make(MAXIMUM_FILE_READ_BYTES, b'\x00')
        self.file_read_storage = Some(storage)
        storage
      }
    }
    self.search_reader(path, FileReadBuffer::new(reader, storage))
  } else {
    self.search_reader(path, reader)
  }
}

///|
async fn SearchWorker::search_reader(
  self : SearchWorker,
  path : String,
  rdr : &@searcher.Reader,
) -> SearchResult {
  let run = (sink : &@searcher.Sink) => {
    self.searcher.search_reader(self.matcher, rdr, sink)
  }
  match self.printer {
    Standard(p) => {
      let sink = p.sink_with_path(self.matcher, path)
      run(sink)
      { has_match: sink.has_match(), stats: sink.stats(), }
    }
    Summary(p) => {
      let sink = p.sink_with_path(self.matcher, path)
      run(sink)
      { has_match: sink.has_match(), stats: sink.stats(), }
    }
    Json(p) => {
      let sink = p.sink_with_path(self.matcher, path)
      run(sink)
      { has_match: sink.has_match(), stats: Some(sink.stats()), }
    }
  }
}

///|
/// Renders any error raised while searching.
fn error_message(e : Error) -> String {
  match e {
    RgError(msg) => msg
    @sys.IoError(..) as e => e.to_string()
    @searcher.ConfigError(_) as e => e.to_string()
    @searcher.IoError(_) as e => e.to_string()
    @cli.CommandIo(_) as e => e.to_string()
    @cli.CommandStderr(_) as e => e.to_string()
    @printer.PrinterError(msg) => msg
    _ => "\{e}"
  }
}
