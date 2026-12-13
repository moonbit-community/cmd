///|
priv struct FindBatch {
  command : Array[String]
  trace : Bool
  values : Array[String]
  base : Int64
  copies : Int64
  limit : Int64
  mut bytes : Int64
  mut directory : (String, @xfs.FileIdentity)?
}

///|
fn FindBatch::new(
  command : Array[String],
  limit~ : Int64 = 65536L,
  trace~ : Bool = false,
) -> FindBatch {
  let mut base = 0L
  let mut copies = 0L
  for argument in command {
    if argument == "{}" {
      copies += 1L
    } else {
      base += @process.argument_bytes(argument)
    }
  }
  {
    command,
    trace,
    values: [],
    base,
    copies,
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
  guard !self.values.is_empty() else { return true }
  let argv : Array[String] = []
  for argument in self.command {
    if argument == "{}" {
      argv.append(self.values)
    } else {
      argv.push(argument)
    }
  }
  // Consume the batch before execution: a failed invocation is never replayed.
  self.values.clear()
  self.bytes = self.base
  let directory = self.directory
  self.directory = None
  if directory is Some((cwd, identity)) {
    // The process API takes a path. Detect replacements made by earlier
    // actions before passing that path to the launcher.
    let current = path_identity(cwd, true) catch {
      error => {
        @stdio.stderr.write(
          "find: -execdir: \{@quoting.locale_word(cwd)}: \{find_error_message(error)}\n",
        )
        return false
      }
    }
    if current != identity {
      @stdio.stderr.write(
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
  let cost = @process.argument_bytes(path) * self.copies
  if self.base + cost > self.limit {
    @stdio.stderr.write(
      "find: argument exceeds \{self.limit} byte execution limit: '\{path}'\n",
    )
    return false
  }
  let succeeded = if self.bytes + cost > self.limit {
    self.flush(execute?)
  } else {
    true
  }
  if self.values.is_empty() && cwd is Some(dir) {
    self.directory = Some((dir, path_identity(dir, true)))
  }
  self.values.push(path)
  self.bytes += cost
  succeeded
}
