///|
priv suberror SortError {
  InvalidSort(String)
}

///|
fn sort_mode(parsed : @args.ParsedArgs) -> @ordering.Sort raise SortError {
  let mut mode : @ordering.Sort = Name
  for (item, value) in parsed.ordered_options() {
    mode = match item {
      "sort" => {
        let value = value.unwrap()
        match value.to_lower() {
          "name" => Name
          "size" => Size
          "version" => Version
          "mtime" => Modified
          "ctime" => Changed
          "none" => Unsorted
          _ => raise InvalidSort(value)
        }
      }
      "mtime-sort" => Modified
      "ctime-sort" => Changed
      "version-sort" => Version
      "unsorted" => Unsorted
      _ => mode
    }
  }
  mode
}

///|
async fn sort_children(
  nodes : Array[TreeNode],
  options : TreeOptions,
) -> Unit raise TreeError {
  guard nodes.length() >= 2 && options.order != Unsorted else { return }
  let ranked : Array[(TreeNode, @ordering.Key)] = []
  for node in nodes {
    // Listed names are data, even when they happen to resolve on this host.
    let key = match options.order {
      _ if options.input is Listing(_, ..) => 0L
      Size =>
        match node.size {
          Some(size) => size
          None => entry_size(node.path)
        }
      Modified | Changed => {
        let changed = options.order == Changed
        if node.time is Some(seconds) &&
          options.date is Some(date) &&
          changed == date.changed {
          seconds
        } else {
          entry_time(node.path, changed)
        }
      }
      _ => 0L
    }
    ranked.push(
      (
        node,
        {
          name: @utf8.encode(node.name),
          directory: node.directory,
          number: key,
        },
      ),
    )
  }
  ranked.sort_by((a, b) => {
    options.order.compare(
      a.1,
      b.1,
      group=options.group,
      reverse=options.reverse,
    )
  })
  for i, entry in ranked {
    nodes[i] = entry.0
  }
}

///|
async fn entry_time(path : String, changed : Bool) -> Int64 raise TreeError {
  let stamp = try {
    if changed {
      @fs.ctime(path, follow_symlink=false)
    } else {
      @fs.mtime(path, follow_symlink=false)
    }
  } catch {
    error =>
      raise TreeError(
        "cannot read time of '" + path + "': " + error.to_string(),
      )
  }
  stamp.sec()
}

///|
async fn entry_size(path : String) -> Int64 raise TreeError {
  let reason = try @fs.file_size(path) catch {
    @os_error.OsError(OperationNotSupported, ..) =>
      "size information is unavailable on this system"
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    _ => "unable to query file metadata"
  } noraise {
    size => return size
  }
  raise TreeError("cannot read size of '\{path}': \{reason}")
}
