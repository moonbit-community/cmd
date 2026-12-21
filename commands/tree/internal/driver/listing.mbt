///|
async fn read_lines(
  reader : &@io.BinaryReader,
  listing : @listing.Listing,
) -> Unit {
  let mut line_number = 0
  let text = @io.Utf8Reader(reader)
  while text.read_until("\n") is Some(line) {
    line_number += 1
    listing.add(line) catch {
      @listing.Orphan(name) =>
        @stdio.stderr.text.write(
          "tree: Orphaned file [\{name}] on line \{line_number}, check tab depth in file.\n",
        )
      @listing.TooDeep(depth) =>
        @stdio.stderr.text.write(
          "tree: Tab depth exceeds maximum path depth (\{depth} >= \{@listing.MAX_TABS}) on line \{line_number}\n",
        )
    }
  }
}

///|
async fn read_listing(
  path : String,
  format : @listing.Format,
  links~ : Bool,
  options : TreeOptions,
  rules : @pattern.Rules,
) -> TreeNode raise TreeError {
  let listing = @listing.Listing::new(format, links~)
  let kind = try {
    if path == "." {
      read_lines(@stdio.stdin, listing)
      @fs.Directory
    } else {
      let file = @fs.open(path, mode=ReadOnly) catch {
        _ =>
          return {
            name: path,
            path,
            kind: Unknown,
            directory: false,
            children: [],
            numbers: no_numbers,
            size: None,
            time: None,
            info: None,
            detail: Missing,
          }
      }
      defer file.close()
      let kind = file.kind()
      if kind != Directory {
        read_lines(file, listing)
      }
      kind
    }
  } catch {
    error =>
      raise TreeError("cannot read listing '\{path}': " + error.to_string())
  }
  let size = if options.show_size { Some(0L) } else { None }
  let (numbers, _) = options.entry_numbers(path, kind, root=true)
  let root : TreeNode = {
    name: path,
    path,
    kind,
    directory: true,
    children: [],
    numbers,
    size,
    time: if options.date is Some(date) {
      Some(entry_time(path, date.changed))
    } else {
      None
    },
    info: None,
    detail: ListedContents,
  }
  let synthetic = options.zero_numbers()
  let pending = [(listing.root, root, 0, false, "")]
  while pending.pop() is Some((entry, parent, depth, matched, base)) {
    // tree 2.2.1 filters in input order before sorting. A matching directory
    // admits its subtree and subsequent entries in this sibling list.
    let mut matched = matched
    for name, child in entry.children {
      let directory = child.kind is Directory || !child.children.is_empty()
      if (options.directories_only && !directory) ||
        (depth > 0 && !options.all && name.has_prefix(".")) {
        continue
      }
      if !matched {
        let included = @pattern.matches_any(
          options.includes,
          name,
          directory,
          options.ignore_case,
        )
        if directory {
          matched = options.match_dirs && included
        } else if (!options.includes.is_empty() && !included) ||
          @pattern.matches_any(
            options.excludes,
            name,
            false,
            options.ignore_case,
          ) {
          continue
        }
      }
      if options.prune && !matched && directory && child.children.is_empty() {
        continue
      }
      let (show, info) = rules.select(base, name, directory)
      if !show {
        continue
      }
      // Input names have device zero, distinct from the input file.
      let descend = !options.one_file_system &&
        !child.children.is_empty() &&
        !(options.level is Some(limit) && depth + 1 >= limit)
      let node : TreeNode = {
        name,
        kind: match child.kind {
          File => Regular
          Directory => Directory
          Link(_) => SymLink
        },
        directory,
        detail: match child.kind {
          Link(target) => Target(target)
          _ if descend => ListedContents
          _ => Plain
        },
        numbers: synthetic,
        size,
        info,
        time: if options.date is Some(_) {
          Some(0L)
        } else {
          None
        },
        children: [],
        path: if options.full_path ||
          options.format is Html(_) ||
          options.hyperlink is Some(_) {
          join_path(parent.path, name)
        } else {
          name
        },
      }
      parent.children.push(node)
      if descend {
        pending.push((child, node, depth + 1, matched, base + "/" + name))
      }
    }
    sort_children(parent.children, options)
  }
  root
}
