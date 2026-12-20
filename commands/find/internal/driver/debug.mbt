///|
priv struct FindDebug {
  mut search : Bool
  mut stat : Bool
  mut time : Bool
  mut exec : Bool
  mut expression : @expression.Diagnostics?
  mut previous_depth : Int32
}

///|
fn FindDebug::new() -> FindDebug {
  {
    search: false,
    stat: false,
    time: false,
    exec: false,
    expression: None,
    previous_depth: -2147483648,
  }
}

///|
async fn FindDebug::parse(self : FindDebug, flags : String) -> Bool {
  let mut help = false
  let trimmed = flags.trim_start(chars=",")
  if trimmed.is_empty() {
    raise @expression.ParseError(
      "Empty argument to the -D option.\nTry 'find --help' for more information.",
    )
  }
  // GNU reports the prefix ending at the first token for every unknown flag.
  let first_end = flags.length() -
    trimmed.length() +
    trimmed.find(",").unwrap_or(trimmed.length())
  for flag in flags.split(",") {
    match flag {
      "" => continue
      "search" => self.search = true
      "stat" => self.stat = true
      "time" => self.time = true
      "exec" => self.exec = true
      "tree" | "opt" | "rates" | "all" => {
        let trace = match self.expression {
          Some(trace) => trace
          None => @expression.Diagnostics::new()
        }
        trace.enable(flag)
        self.expression = Some(trace)
        if flag == "all" {
          self.search = true
          self.stat = true
          self.time = true
          self.exec = true
        }
      }
      "help" => help = true
      _ => {
        let word = @quoting.locale_word(flags[:first_end].to_owned())
        @stdio.stderr.text.write(
          "find: Ignoring unrecognised debug flag \{word}\n",
        )
      }
    }
  }
  if help {
    let usage =
      #|Valid arguments for -D:
      #|exec       Show diagnostic information relating to -exec, -execdir, -ok and -okdir
      #|opt        Show diagnostic information relating to optimisation
      #|rates      Indicate how often each predicate succeeded
      #|search     Navigate the directory tree verbosely
      #|stat       Trace calls to stat(2) and lstat(2)
      #|time       Show diagnostic information relating to time-of-day and timestamp comparisons
      #|tree       Display the expression tree
      #|all        Set all of the debug flags (but help)
      #|help       Explain the various -D options
      #|
    @stdio.stdout.text.write(usage)
  }
  help
}

///|
fn access_path(path : String, depth : Int32, follows_links : Bool) -> String {
  if depth == 0 || follows_links {
    path
  } else {
    base_name(path)
  }
}

///|
async fn FindDebug::early(
  self : FindDebug,
  path : String,
  depth : Int32,
  access : String,
  info : String,
) -> Unit {
  let quoted = @quoting.locale_word(path)
  let level = if depth < 10 { " \{depth}" } else { depth.to_string() }
  @stdio.stderr.text.write(
    "consider_visiting (early): \{quoted}: fts_info=\{info}, fts_level=\{level}, prev_depth=\{self.previous_depth} fts_path=\{quoted}, fts_accpath=\{@quoting.locale_word(access)}\n",
  )
  self.previous_depth = depth
}

///|
async fn FindDebug::visit(
  self : FindDebug,
  entry : Entry,
  post : Bool,
  evaluate : Bool,
) -> Unit {
  let dangling = self.stat && entry.follows_links && entry.kind == Some(SymLink)
  guard self.search || dangling else { return }
  let access = access_path(entry.path, entry.depth, entry.follows_links)
  let info = match entry.kind {
    Some(Directory) => if post { "FTS_DP" } else { "FTS_D " }
    None => "FTS_NS"
    _ if entry.stat is Pending(_, ..) => "FTS_NSOK"
    Some(Regular) => "FTS_F "
    Some(SymLink) => if entry.follows_links { "FTS_SLNONE" } else { "FTS_SL" }
    _ => "FTS_DEFAULT"
  }
  if self.search && entry.kind is Some(_) {
    self.early(entry.path, entry.depth, access, info)
  }
  if dangling {
    trace_stat_call(access)
    trace_fallback(access)
  }
  if self.search {
    let directory = if entry.directory is Some(_) { 1 } else { 0 }
    let skipped = if evaluate { 0 } else { 1 }
    let stat = if entry.stat is Loaded { 1 } else { 0 }
    let known = if entry.kind is Some(_) { 1 } else { 0 }
    @stdio.stderr.text.write(
      "consider_visiting (late): \{@quoting.locale_word(entry.path)}: fts_info=\{info}, isdir=\{directory} ignore=\{skipped} have_stat=\{stat} have_type=\{known} \n",
    )
  }
}

///|
async fn FindDebug::lookup_error(
  self : FindDebug,
  path : String,
  depth : Int32,
  follows_links : Bool,
  error : @os_error.OsError,
) -> Unit {
  let access = access_path(path, depth, follows_links)
  if self.search {
    self.early(path, depth, access, "FTS_NS")
  }
  // GNU checks failed child lookups for a link loop before reporting them.
  if self.stat && depth > 0 {
    trace_stat_call(access)
    if follows_links && error is @os_error.OsError(NotFound | NotDirectory, ..) {
      trace_fallback(access)
    }
  }
}

///|
async fn trace_stat_call(path : String) -> Unit {
  @stdio.stderr.text.write("debug_stat (\{path})\n")
}

///|
async fn trace_fallback(path : String) -> Unit {
  @stdio.stderr.text.write(
    "fallback_stat(): stat(\{path}) failed; falling back on lstat()\n",
  )
}
