///|
priv suberror SelectionError {
  SelectionError(Int32, String)
}

///|
priv enum DirectoryAction {
  Read
  Skip
  Recurse
}

///|
priv struct FileRule {
  pattern : @fswalk.Glob
  included : Bool
  descendant_only : Bool
}

///|
priv struct Selection {
  mut directories : DirectoryAction
  mut follow : Bool
  mut devices : Bool?
  files : Array[FileRule]
  excluded_dirs : Array[@fswalk.Glob]
}

///|
fn file_error(error : Error) -> String {
  match @stream.transport_cause(error) {
    SelectionError(_, message) => message
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    other => other.to_string()
  }
}

///|
fn directory_action(value : String) -> DirectoryAction raise SelectionError {
  if !value.is_empty() {
    if "skip".has_prefix(value) {
      return Skip
    }
    if "read".has_prefix(value) && !"recurse".has_prefix(value) {
      return Read
    }
    if "recurse".has_prefix(value) && !"read".has_prefix(value) {
      return Recurse
    }
  }
  let kind = if "read".has_prefix(value) && "recurse".has_prefix(value) {
    "ambiguous"
  } else {
    "invalid"
  }
  let quoted = @quoting.locale_quote(@utf8.encode(value)[:])
  raise SelectionError(
    1,
    "grep: \{kind} argument \{quoted} for '--directories'\nValid arguments are:\n  - 'read'\n  - 'recurse'\n  - 'skip'\nUsage: grep [OPTION]... PATTERNS [FILE]...\nTry 'grep --help' for more information.",
  )
}

///|
async fn selection_from_args(parsed : @args.ParsedArgs) -> Selection {
  let selection : Selection = {
    directories: Read,
    follow: false,
    devices: None,
    files: [],
    excluded_dirs: [],
  }
  let seen : Map[String, Int32] = Map([])
  for option in parsed.order {
    match option {
      "recursive" => selection.directories = Recurse
      "dereference-recursive" => {
        selection.directories = Recurse
        selection.follow = true
      }
      "directories"
      | "devices"
      | "include"
      | "exclude"
      | "exclude-dir"
      | "exclude-from" => {
        let index = seen.get(option).unwrap_or(0)
        let value = parsed.occurrences[option][index].unwrap()
        seen[option] = index + 1
        match option {
          "directories" => selection.directories = directory_action(value)
          "devices" =>
            selection.devices = Some(
              match value {
                "skip" => false
                "read" => true
                _ => raise SelectionError(2, "grep: unknown devices method")
              },
            )
          "exclude-dir" =>
            selection.excluded_dirs.push(
              @fswalk.Glob::compile(value.trim_end(chars="/").to_owned()),
            )
          "exclude-from" => {
            let contents = read_text(value) catch {
              error =>
                raise SelectionError(2, "grep: \{value}: \{file_error(error)}")
            }
            for line in contents.split("\n") {
              let line = line.trim_end(chars=" \t\r\u000b\u000c")
              if !line.is_empty() {
                // grep reads the descendant rules first. Stdin is exhausted when it reads the operand rules.
                selection.files.push({
                  pattern: @fswalk.Glob::compile(line.to_owned()),
                  included: false,
                  descendant_only: value == "-",
                })
              }
            }
          }
          _ =>
            selection.files.push({
              pattern: @fswalk.Glob::compile(value),
              included: option == "include",
              descendant_only: false,
            })
        }
      }
      _ => ()
    }
  }
  selection
}

///|
fn matches_name(pattern : @fswalk.Glob, path : String, operand : Bool) -> Bool {
  if !operand {
    return pattern.matches(@path.Path(path).basename().to_owned())
  }
  let path = if @path.sep == '\\' {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
  if pattern.matches(path) {
    return true
  }
  for index in 0..<path.length() {
    if path[index] == '/' && pattern.matches(path[index + 1:].to_owned()) {
      return true
    }
  }
  false
}

///|
fn Selection::accepts(self : Selection, path : String, operand : Bool) -> Bool {
  let mut default = true
  for index = self.files.length() - 1; index >= 0; index = index - 1 {
    let rule = self.files[index]
    if operand && rule.descendant_only {
      continue
    }
    if matches_name(rule.pattern, path, operand) {
      return rule.included
    }
    default = !rule.included
  }
  default
}

///|
priv struct Search {
  selection : Selection
  options : GrepOptions
  matcher : Matcher
  multiple : Bool
  previous_group : Ref[Bool]
  stdin_position : Ref[Int64]
  mut matched : Bool
  mut failed : Bool
}

///|
async fn Search::error(self : Search, path : String, message : String) -> Unit {
  self.failed = true
  if !self.options.suppress_messages {
    @stdio.stderr.text.write("grep: \{path}: \{message}\n")
  }
}

///|
async fn Search::file(self : Search, path : String, descendant : Bool) -> Unit {
  let prefix = !self.options.no_filename &&
    (self.multiple || descendant || self.options.force_filename)
  let matched = process_source(
    path,
    self.matcher,
    self.options,
    prefix,
    self.previous_group,
    self.stdin_position,
  ) catch {
    error => {
      self.error(path, file_error(error))
      return
    }
  }
  if matched {
    self.matched = true
  }
}

///|
priv enum Visit {
  Enter(String, Bool)
  Leave(String)
}

///|
async fn Search::operand(
  self : Search,
  root : String,
  implicit~ : Bool,
) -> Unit {
  if root == "-" {
    self.file(root, false)
    return
  }
  let stack : Array[Visit] = [Enter(root, true)]
  let ancestors : Set[String] = Set([])
  let selection = self.selection
  while stack.pop() is Some(step) {
    guard step is Enter(path, operand) else {
      if step is Leave(canonical) {
        ancestors.remove(canonical)
      }
      continue
    }
    let kind = @fs.kind(path, follow_symlink=operand || selection.follow) catch {
      error => {
        self.error(path, file_error(error))
        continue
      }
    }
    match kind {
      Directory => {
        if !(implicit && operand) &&
          selection.excluded_dirs.any(glob => matches_name(glob, path, operand)) {
          continue
        }
        match selection.directories {
          Skip => continue
          Read => {
            self.error(path, "Is a directory")
            continue
          }
          Recurse => ()
        }
        if selection.follow {
          let canonical = @fs.realpath(path) catch {
            error => {
              self.error(path, file_error(error))
              continue
            }
          }
          if ancestors.contains(canonical) {
            if !self.options.suppress_messages {
              @stdio.stderr.text.write(
                "grep: \{path}: warning: recursive directory loop\n",
              )
            }
            continue
          }
          ancestors.insert(canonical)
          stack.push(Leave(canonical))
        }
        let entries = @fswalk.read_directory(path) catch {
          error => {
            self.error(path, file_error(error))
            continue
          }
        }
        entries.sort_by((a, b) => a.lexical_compare(b))
        for index = entries.length() - 1; index >= 0; index = index - 1 {
          let name = entries[index]
          let child = if implicit && operand {
            name
          } else if path.has_suffix("/") ||
            (@path.sep == '\\' && path.has_suffix("\\")) {
            path + name
          } else {
            path + @path.sep.to_string() + name
          }
          stack.push(Enter(child, false))
        }
      }
      SymLink => continue
      _ => {
        if kind != Regular &&
          !selection.devices.unwrap_or(operand || selection.follow) {
          continue
        }
        if selection.accepts(path, operand) {
          self.file(path, !operand)
          if self.matched && self.options.quiet {
            return
          }
        }
      }
    }
  }
}
