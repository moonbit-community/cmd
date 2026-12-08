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
  for index = entries.length(); index > 0; index = index - 1 {
    stack.push((join_path(path, entries[index - 1]), depth + 1, None))
  }
}

///|
async fn Entry::read(
  path : String,
  root : String,
  depth : Int32,
  links : @expression.LinkMode,
  need_identity : Bool,
  read_directory : async (String) -> Array[String],
) -> Entry {
  let lookup = find_lookup_path(path)
  let follows_links = links.follows(depth)
  let mut failed = false
  let mut followed_link = false
  let kind = try {
    let physical = @fs.kind(lookup, follow_symlink=false)
    if follows_links && physical == SymLink {
      followed_link = true
      Some(@fs.kind(lookup)) catch {
        @os_error.OSError(_) as err if err.is_ENOENT() =>
          Some(@fs.kind(lookup, follow_symlink=false))
        err => raise err
      }
    } else {
      Some(physical)
    }
  } catch {
    @os_error.OSError(_) as err if depth > 0 && !is_link_loop(err) => {
      @stdio.stderr.write(
        "find: \{@quoting.locale_word(path)}: \{find_os_message(err)}\n",
      )
      failed = true
      // An enumerated name can still match pathname predicates. A link with
      // a non-directory target component also retains its own stat fields.
      if follows_links && err.is_ENOTDIR() {
        Some(@fs.kind(lookup, follow_symlink=false)) catch {
          @os_error.OSError(_) => None
          err => raise err
        }
      } else {
        None
      }
    }
    err => raise err
  }
  let entry : Entry = {
    path,
    root,
    depth,
    lookup,
    follows_links,
    kind,
    failed,
    identity: if need_identity && kind is Some(_) {
      Deferred
    } else {
      Unused
    },
    size: Unloaded,
    atime: Unloaded,
    mtime: Unloaded,
    ctime: Unloaded,
    directory: if kind == Some(Directory) {
      Some({ path, read: read_directory, state: Unread, })
    } else {
      None
    },
  }
  if entry.identity is Deferred &&
    (depth == 0 || kind == Some(Directory) || followed_link) {
    entry.capture_identity()
  }
  entry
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
  let expression : Expression = if parser.implicit_print() {
    And(expression, Action(Write(Stdout, Path(zero=false))))
  } else {
    expression
  }
  let stack : Array[(String, Int32, Entry?)] = []
  let ancestors : Array[(DirectoryKey, String)] = []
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
    let in_depth = depth >= parser.min_depth && depth <= parser.max_depth
    let entry : Entry = if previous is Some(entry) {
      entry
    } else {
      let entry = Entry::read(
        path,
        root,
        depth,
        parser.links,
        in_depth && needs.identity,
        read_directory,
      ) catch {
        @os_error.OSError(_) as err => {
          @stdio.stderr.write(
            "find: \{@quoting.locale_word(path)}: \{find_os_message(err)}\n",
          )
          failed = true
          continue
        }
        err => raise err
      }
      if parser.links is Logical && entry.kind == Some(Directory) {
        if ancestors.length() > depth {
          ancestors.truncate(depth)
        }
        let key = directory_key(entry.lookup) catch {
          err => {
            @stdio.stderr.write(
              "find: \{@quoting.locale_word(path)}: \{find_error_message(err)}\n",
            )
            failed = true
            continue
          }
        }
        if ancestors.iter().find_first(a => a.0 == key) is Some((_, ancestor)) {
          @stdio.stderr.write(
            "find: File system loop detected; \{@quoting.locale_word(path)} is part of the same file system loop as \{@quoting.locale_word(ancestor)}.\n",
          )
          failed = true
          continue
        }
        ancestors.push((key, path))
      }
      entry
    }
    if in_depth && previous is None {
      entry.load_stat_fields(needs)
    }
    if parser.depth_first &&
      previous is None &&
      entry.kind == Some(Directory) &&
      depth < parser.max_depth {
      stack.push((path, depth, Some(entry)))
      match entry.directory.unwrap().names() {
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
    if entry.failed || entry.directory is Some({ state: Failed, .. }) {
      failed = true
    }
    if !parser.depth_first &&
      entry.kind == Some(Directory) &&
      depth < parser.max_depth &&
      !prune {
      match entry.directory.unwrap().names() {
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
