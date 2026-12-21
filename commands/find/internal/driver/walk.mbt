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
  mut pruned : Bool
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
    @os_error.OsError(_, ..) as error => {
      self.state = Failed
      @stdio.stderr.text.write(
        "find: \{@quoting.locale_word(self.path)}: \{find_os_message(error)}\n",
      )
      None
    }
    error => raise error
  }
}

///|
async fn Entry::is_empty(self : Entry) -> Bool {
  if self.kind == Some(Regular) {
    return self.byte_size() == Some(0L)
  }
  guard self.kind == Some(Directory) else { return false }
  let directory : DirectoryVisit = match self.directory {
    Some(visit) => visit
    // An earlier action may have replaced a listed file with a directory.
    None =>
      {
        path: self.path,
        read: path => @fswalk.read_directory(path),
        state: Unread,
        pruned: false,
      }
  }
  match directory.names(fresh=true) {
    Some(names) => names.is_empty()
    None => {
      self.failed = true
      false
    }
  }
}

///|
priv enum Visit {
  New(@fs.FileKind?)
  Post(Entry)
}

///|
async fn push_children(
  stack : Array[(String, Int32, Visit)],
  path : String,
  depth : Int32,
  entries : Array[String],
  remember_kinds : Bool,
) -> Unit {
  for index = entries.length(); index > 0; index = index - 1 {
    let child = join_path(path, entries[index - 1])
    // A child process can replace a sibling between visits. Preserve the
    // directory-entry type before handing control to those actions.
    let kind = if remember_kinds {
      Some(@fs.kind(child, follow_symlink=false)) catch {
        @os_error.OsError(_, ..) => None
        err => raise err
      }
    } else {
      None
    }
    stack.push((child, depth + 1, New(kind)))
  }
}

///|
async fn Entry::read(
  path : String,
  root : String,
  depth : Int32,
  hint : @fs.FileKind?,
  parser : Parser,
  debug : FindDebug,
  needs : MetadataNeeds,
  read_directory : async (String) -> Array[String],
) -> Entry {
  let lookup = find_lookup_path(path)
  let follows_links = parser.links.follows(depth)
  let mut failed = false
  let mut followed_link = false
  let kind = try {
    let physical = match hint {
      Some(kind) => kind
      None => @fs.kind(lookup, follow_symlink=false)
    }
    if follows_links && physical == SymLink {
      followed_link = true
      Some(@fs.kind(lookup)) catch {
        @os_error.OsError(NotFound, ..) =>
          Some(@fs.kind(lookup, follow_symlink=false))
        err => raise err
      }
    } else {
      Some(physical)
    }
  } catch {
    @os_error.OsError(_, ..) as err if depth > 0 && !is_link_loop(err) => {
      debug.lookup_error(path, depth, follows_links, err)
      if !(parser.ignore_race && err is @os_error.OsError(NotFound, ..)) {
        @stdio.stderr.text.write(
          "find: \{@quoting.locale_word(path)}: \{find_os_message(err)}\n",
        )
        failed = true
      }
      // Pathname tests can still match. A predicate needing a type or stat
      // retries the lookup, including the lstat fallback for broken links.
      None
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
    ignore_race: parser.ignore_race,
    stat: Pending(needs, error_reported=failed),
    identity: Unloaded,
    numbers: Unloaded,
    filesystems: parser.filesystems,
    size: Unloaded,
    atime: Unloaded,
    mtime: Unloaded,
    ctime: Unloaded,
    directory: if kind == Some(Directory) {
      Some({ path, read: read_directory, state: Unread, pruned: false, })
    } else {
      None
    },
  }
  if needs.inode && kind is Some(Regular | Directory) {
    // The inode describes the listed name before any actions replace it.
    entry.load_numbers()
  }
  if depth == 0 || kind == Some(Directory) || (followed_link && kind is Some(_)) {
    entry.stat = Loaded
    entry.load_stat_fields(needs)
  }
  entry
}

///|
async fn walk_find(
  roots : StartingPoints,
  parser : Parser,
  expression : Expression,
  outputs : FindOutputs,
  debug~ : FindDebug = FindDebug::new(),
  read_directory~ : async (String) -> Array[String] = path => {
    @fswalk.read_directory(path)
  },
) -> Bool {
  let expression = expression.optimize(
    parser.optimization,
    implicit_print=parser.implicit_print(),
    trace=debug.expression,
  )
  if debug.expression is Some(trace) && trace.tree {
    @stdio.stderr.text.write(trace.output.to_string())
  }
  let needs = MetadataNeeds::new()
  needs.collect(expression)
  let skipped = MetadataNeeds::new()
  let remember_kinds = parser.actions.any(action => {
    action is Exec(_, _, ..) || (action is Delete && parser.links is Logical)
  })
  let stack : Array[(String, Int32, Visit)] = []
  let ancestors : Array[(DirectoryKey, String)] = []
  let mut failed = false
  let batches : Map[Int32, FindBatch] = Map([])
  let directory_batches : Array[FindBatch] = []
  for action in parser.actions {
    if action is Exec(command, Batch(id), in_dir~) {
      let batch = FindBatch::new(command, trace=debug.exec)
      batches[id] = batch
      if in_dir {
        directory_batches.push(batch)
      }
    }
  }
  let evaluation : FindEvaluation = { outputs, batches, zone: None, debug, }
  let mut root = ""
  let mut root_device = 0UL
  let mut quit = false
  let mut level = 0
  for ;; {
    let next = stack.pop()
    let depth = if next is Some((_, depth, _)) { depth } else { 0 }
    // A level change ends the group even when the next entry is skipped.
    // Flush before a potentially blocking read of the next starting path.
    if level != depth && !flush_batches(directory_batches.iter()) {
      failed = true
    }
    let (path, visit) = if next is Some((path, _, visit)) {
      (path, visit)
    } else {
      guard roots.next() is Some(path) else { break }
      if level == 0 && !flush_batches(directory_batches.iter()) {
        failed = true
      }
      root = path
      (root, New(None))
    }
    level = depth
    let in_depth = depth >= parser.min_depth && depth <= parser.max_depth
    let entry : Entry = match visit {
      Post(entry) => entry
      New(hint) => {
        let entry = Entry::read(
          path,
          root,
          depth,
          hint,
          parser,
          debug,
          if in_depth {
            needs
          } else {
            skipped
          },
          read_directory,
        ) catch {
          @os_error.OsError(_, ..) as err => {
            debug.lookup_error(path, depth, parser.links.follows(depth), err)
            @stdio.stderr.text.write(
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
              @stdio.stderr.text.write(
                "find: \{@quoting.locale_word(path)}: \{find_error_message(err)}\n",
              )
              failed = true
              continue
            }
          }
          if ancestors.iter().find_first(a => a.0 == key) is Some((_, ancestor)) {
            if debug.search {
              debug.early(path, depth, path, "FTS_DC")
            }
            @stdio.stderr.text.write(
              "find: File system loop detected; \{@quoting.locale_word(path)} is part of the same file system loop as \{@quoting.locale_word(ancestor)}.\n",
            )
            failed = true
            continue
          }
          ancestors.push((key, path))
        }
        entry
      }
    }
    let post = visit is Post(_)
    let descend = !post &&
      entry.directory is Some(_) &&
      depth < parser.max_depth
    if descend && parser.same_device {
      // Preserve the directory's device across actions. A pruned directory
      // never needs the result, even if it could not be opened.
      entry.load_numbers()
    }
    let evaluate = in_depth &&
      (entry.directory is None || post == parser.depth_first)
    if debug.search || debug.stat {
      debug.visit(entry, post, evaluate)
    }
    if evaluate {
      ignore(expression.evaluate(entry, evaluation)) catch {
        SkipEntry => ()
        QuitWalk => {
          quit = true
          if entry.failed {
            failed = true
          }
          break
        }
        error => raise error
      }
    }
    if entry.failed || entry.directory is Some({ state: Failed, .. }) {
      failed = true
    }
    if !post && entry.directory is Some(directory) {
      if parser.depth_first || debug.search {
        stack.push((path, depth, Post(entry)))
      }
      if descend && !directory.pruned {
        if parser.same_device {
          guard entry.mount() is Some(mount) else {
            failed = true
            continue
          }
          if depth == 0 {
            root_device = mount.device()
          } else if mount.device() != root_device {
            continue
          }
        }
        match directory.names() {
          Some(entries) =>
            push_children(stack, path, depth, entries, remember_kinds)
          None => failed = true
        }
      }
    }
  }
  let completed = flush_batches(batches.values())
  if !quit && debug.expression is Some(trace) && trace.rates {
    @stdio.stderr.text.write(expression.success_rates())
  }
  failed || !completed || roots is List({ failed: true, .. })
}
