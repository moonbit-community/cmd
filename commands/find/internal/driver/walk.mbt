///|
priv enum DirectoryState {
  Unread
  Failed
  Read(Array[String])
}

///|
priv struct DirectoryVisit {
  path : String
  read : async (String) -> Array[String]
  mut state : DirectoryState
}

///|
async fn DirectoryVisit::names(
  self : DirectoryVisit,
  fresh~ : Bool = false,
) -> Array[String]? {
  if fresh {
    self.state = Unread
  }
  match self.state {
    Read(names) => return Some(names)
    Failed => return None
    Unread => ()
  }
  try {
    let names = (self.read)(self.path)
    self.state = Read(names)
    Some(names)
  } catch {
    @os_error.OSError(_) as error => {
      self.state = Failed
      @stdio.stderr.write(
        "find: \{@quoting.locale_word(self.path)}: \{find_os_message(error)}\n",
      )
      None
    }
    error => raise error
  }
}

///|
fn push_children(
  stack : Array[(String, Int32, Entry?)],
  path : String,
  depth : Int32,
  entries : Array[String],
) -> Unit {
  entries.sort_by((left, right) => left.lexical_compare(right))
  for index = entries.length(); index > 0; index = index - 1 {
    stack.push((join_path(path, entries[index - 1]), depth + 1, None))
  }
}

///|
async fn walk_find(
  roots : StartingPoints,
  parser : Parser,
  expression : Expression,
  outputs : FindOutputs,
  read_directory~ : async (String) -> Array[String] = path => {
    @fswalk.read_directory(path)
  },
) -> Bool {
  let expression = expression.optimize()
  let needs = expression.metadata_needs()
  let expression : Expression = if parser.actions.is_empty() {
    And(expression, Action(Write(Stdout, Path(zero=false))))
  } else {
    expression
  }
  let stack : Array[(String, Int32, Entry?)] = []
  let mut failed = false
  let batches : Map[Int32, FindBatch] = Map([])
  for action in parser.actions {
    if action is Exec(command, Some(id)) {
      batches[id] = FindBatch::new(command)
    }
  }
  let evaluation : FindEvaluation = { outputs, batches, }
  let mut root = ""
  for ;; {
    let (path, depth, previous) = if stack.pop() is Some(visit) {
      visit
    } else {
      guard roots.next() is Some(path) else { break }
      root = path
      (root, 0, None)
    }
    let kind = try {
      match previous {
        Some(entry) => Some(entry.kind)
        None => @fsops.kind_if_exists(find_lookup_path(path))
      }
    } catch {
      @os_error.OSError(_) as err => {
        @stdio.stderr.write(
          "find: \{@quoting.locale_word(path)}: \{find_os_message(err)}\n",
        )
        failed = true
        continue
      }
      err => raise err
    }
    guard kind is Some(kind) else {
      @stdio.stderr.write(
        "find: \{@quoting.locale_word(path)}: No such file or directory\n",
      )
      failed = true
      continue
    }
    let directory : DirectoryVisit? = if kind == Directory {
      Some({ path, read: read_directory, state: Unread, })
    } else {
      None
    }
    let in_depth = depth >= parser.min_depth && depth <= parser.max_depth
    let entry : Entry = match previous {
      Some(entry) => { ..entry, directory, }
      None =>
        {
          path,
          root,
          depth,
          kind,
          size: Unloaded,
          atime: Unloaded,
          mtime: Unloaded,
          ctime: Unloaded,
          failed: false,
          directory,
        }
    }
    if in_depth {
      entry.load_stat_fields(needs)
    }
    if parser.depth_first &&
      previous is None &&
      kind == Directory &&
      depth < parser.max_depth {
      stack.push((path, depth, Some(entry)))
      match directory.unwrap().names() {
        Some(entries) => push_children(stack, path, depth, entries)
        None => failed = true
      }
      continue
    }
    let (_, prune) = if in_depth {
      expression.evaluate(entry, evaluation) catch {
        QuitWalk => {
          if entry.failed {
            failed = true
          }
          break
        }
        error => raise error
      }
    } else {
      (false, false)
    }
    if entry.failed || directory is Some({ state: Failed, .. }) {
      failed = true
    }
    if !parser.depth_first &&
      kind == Directory &&
      depth < parser.max_depth &&
      !prune {
      match directory.unwrap().names() {
        Some(entries) => push_children(stack, path, depth, entries)
        None => failed = true
      }
    }
  }
  for _, batch in batches {
    if !batch.flush() {
      failed = true
    }
  }
  failed || roots is List({ failed: true, .. })
}
