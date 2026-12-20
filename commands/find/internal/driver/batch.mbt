///|
priv struct FindBatch {
  prefix : Array[String]
  trace : Bool
  mut argv : Array[String]
  base : Int64
  limit : Int64
  mut bytes : Int64
  mut directory : (String, @xfs.FileIdentity)?
}

///|
fn FindBatch::new(
  prefix : Array[String],
  limit~ : Int64 = 65536L,
  trace~ : Bool = false,
) -> FindBatch {
  let base = prefix.fold(init=0L, (size, arg) => {
    size + @process.argument_bytes(arg)
  })
  {
    prefix,
    trace,
    argv: prefix.copy(),
    base,
    limit,
    bytes: base,
    directory: None,
  }
}

///|
async fn FindBatch::flush(
  self : FindBatch,
  execute? : async (Array[String]) -> Bool,
) -> Bool {
  guard self.argv.length() > self.prefix.length() else { return true }
  // Consume the batch before execution: a failed invocation is never replayed.
  let argv = self.argv
  self.argv = self.prefix.copy()
  self.bytes = self.base
  let directory = self.directory
  self.directory = None
  if directory is Some((cwd, identity)) {
    // The process API takes a path. Detect replacements made by earlier
    // actions before passing that path to the launcher.
    let current = path_identity(cwd, true) catch {
      error => {
        @stdio.stderr.text.write(
          "find: -execdir: \{@quoting.locale_word(cwd)}: \{find_error_message(error)}\n",
        )
        return false
      }
    }
    if current != identity {
      @stdio.stderr.text.write(
        "find: -execdir: working directory changed: \{@quoting.locale_word(cwd)}\n",
      )
      return false
    }
    return run_find_child(argv, cwd~, trace=self.trace)
  }
  match execute {
    Some(invoke) => invoke(argv)
    None => run_find_child(argv, trace=self.trace)
  }
}

///|
async fn flush_batches(batches : Iter[FindBatch]) -> Bool {
  let mut ok = true
  for batch in batches {
    if !batch.flush() {
      ok = false
    }
  }
  ok
}

///|
async fn FindBatch::push(
  self : FindBatch,
  path : String,
  cwd? : String,
  execute? : async (Array[String]) -> Bool,
) -> Bool {
  let cost = @process.argument_bytes(path)
  if self.base + cost > self.limit {
    @stdio.stderr.text.write(
      "find: argument exceeds \{self.limit} byte execution limit: '\{path}'\n",
    )
    return false
  }
  let succeeded = if self.bytes + cost > self.limit {
    self.flush(execute?)
  } else {
    true
  }
  if self.directory is None && cwd is Some(dir) {
    self.directory = Some((dir, path_identity(dir, true)))
  }
  self.argv.push(path)
  self.bytes += cost
  succeeded
}
