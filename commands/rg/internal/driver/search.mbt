///|
/// Something to search: a directory entry plus application level filtering.
pub struct Haystack {
  priv dent : @ignore.DirEntry
  priv strip_dot_prefix : Bool
}

///|
fn Haystack::path(self : Haystack) -> String {
  let p = self.dent.path()
  if self.strip_dot_prefix && p.has_prefix("./") {
    let rest = p[2:].to_owned()
    // Path::strip_prefix also removes any redundant separators.
    let mut r = rest
    while r.has_prefix("/") {
      r = r[1:].to_owned()
    }
    r
  } else {
    p
  }
}

///|
fn Haystack::is_stdin(self : Haystack) -> Bool {
  self.dent.is_stdin()
}

///|
async fn Haystack::is_explicit(self : Haystack) -> Bool {
  self.is_stdin() || (self.dent.depth() == 0 && !self.is_dir())
}

///|
async fn Haystack::is_dir(self : Haystack) -> Bool {
  guard self.dent.file_type() is Some(ft) else { return false }
  if ft is Dir {
    return true
  }
  self.dent.path_is_symlink() && is_dir_path(self.dent.path())
}

///|
fn Haystack::is_file(self : Haystack) -> Bool {
  self.dent.file_type() is Some(File)
}

///|
priv struct HaystackBuilder {
  strip_dot_prefix : Bool
}

///|
async fn HaystackBuilder::build_from_result(
  self : HaystackBuilder,
  result : Result[@ignore.DirEntry, @ignore.IgnoreError],
) -> Haystack? {
  match result {
    Ok(dent) => self.build(dent)
    Err(err) => {
      err_message(err.to_string())
      None
    }
  }
}

///|
async fn HaystackBuilder::build(
  self : HaystackBuilder,
  dent : @ignore.DirEntry,
) -> Haystack? {
  let hay = { dent, strip_dot_prefix: self.strip_dot_prefix, }
  if dent.error() is Some(err) {
    ignore_message(err.to_string())
  }
  if hay.is_explicit() {
    return Some(hay)
  }
  if hay.is_file() {
    return Some(hay)
  }
  if !hay.is_dir() {
    log_debug(
      "rg::haystack",
      "ignoring \{dent.path()}: failed to pass haystack filter",
    )
  }
  None
}

///|
fn ExecutionPlan::haystack_builder(self : ExecutionPlan) -> HaystackBuilder {
  { strip_dot_prefix: self.input.paths.has_implicit_path, }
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
  binary_implicit : @searcher.BinaryDetection
  binary_explicit : @searcher.BinaryDetection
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
    binary_implicit: self.search.binary.implicit,
    binary_explicit: self.search.binary.explicit,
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
  let bin = if haystack.is_explicit() {
    self.binary_explicit
  } else {
    self.binary_implicit
  }
  let path = haystack.path()
  self.searcher.set_binary_detection(bin)
  if haystack.is_stdin() {
    self.search_reader(path, StdinReader::{ })
  } else if self.should_preprocess(path) {
    self.search_preprocessor(path)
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
fn SearchWorker::should_preprocess(self : SearchWorker, path : String) -> Bool {
  if self.preprocessor is None {
    return false
  }
  if self.preprocessor_globs.is_empty() {
    return true
  }
  !self.preprocessor_globs.matched(path, false).is_ignore()
}

///|
async fn SearchWorker::search_preprocessor(
  self : SearchWorker,
  path : String,
) -> SearchResult {
  let bin = self.preprocessor.unwrap()
  // Make sure the file can be opened (like Rust's File::open).
  let f = @sys.File::open(path)
  f.close()
  let cmd_desc = "\"\{bin}\" \"\{path}\""
  let rdr = @cli.CommandReader::new(bin, [path], stdin_path=path) catch {
    e =>
      raise RgError("preprocessor command could not start: '\{cmd_desc}': \{e}")
  }
  defer (rdr.close() catch { _ => () })
  let result = try
    self.search_reader(path, CommandOutputReader::{ rdr, })
  catch {
    e =>
      raise RgError(
        "preprocessor command failed: '\{cmd_desc}': \{error_message(e)}",
      )
  } noraise {
    r => r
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
