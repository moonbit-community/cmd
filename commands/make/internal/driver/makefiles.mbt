///|
// GNU make resolves every relative include from the invocation directory,
// even when the including makefile was found elsewhere.
async fn read_makefile(
  cwd : String,
  name : String,
  include_dirs : Array[String],
) -> (String, String)? {
  let candidates = if @path.Path(name).is_absolute() {
    [name]
  } else {
    [name, ..include_dirs.map(dir => path_in(dir, name))]
  }
  for file in candidates {
    let contents = @fs.read_file(path_in(cwd, file)) catch {
      @os_error.OSError(_) as err if err.is_ENOENT() || err.is_ENOTDIR() =>
        continue
      err => raise err
    }
    return Some((file, contents.text()))
  }
  None
}

///|
async fn missing_makefile(name : String, location : String) -> MakeError {
  @stdio.stderr.write("\{location}: \{name}: No such file or directory\n")
  MakeError("*** No rule to make target '\{name}'.  Stop.")
}

///|
fn record_makefile(database : Database, name : String) -> Unit {
  let files = database.variables
    .get("MAKEFILE_LIST")
    .map(v => v.value)
    .unwrap_or("")
  database.variables["MAKEFILE_LIST"] = {
    value: if files == "" {
      name
    } else {
      files + " " + name
    },
    immediate: true,
    origin: File,
  }
}

///|
async fn read_inputs(
  database : Database,
  requested_files : Array[String],
  evaluations : Array[String],
  search_path : Array[String],
) -> Unit {
  let include_dirs : Array[String] = []
  for dir in search_path {
    if dir == "-" {
      include_dirs.clear()
    } else {
      let trimmed = dir.trim_end(chars="/")
      include_dirs.push(
        if trimmed.is_empty() {
          dir
        } else {
          trimmed.to_owned()
        },
      )
    }
  }
  for text in evaluations {
    parse_makefile(text, database, "<builtin>", 0, include_dirs~)
  }
  // GNU starts MAKEFILE_LIST after evaluating command-line definitions.
  database.variables["MAKEFILE_LIST"] = {
    value: "",
    immediate: true,
    origin: File,
  }
  if requested_files.is_empty() {
    // Probe the actual spelling on case-insensitive filesystems.
    let names = @fs.readdir(database.cwd, sort=false)
    for candidate in ["GNUmakefile", "makefile", "Makefile"] {
      if !names.contains(candidate) {
        continue
      }
      if read_makefile(database.cwd, candidate, []) is Some((file, text)) {
        record_makefile(database, file)
        parse_makefile(text, database, file, 0, include_dirs~)
        break
      }
    }
  } else {
    for file in requested_files {
      let text = if file == "-" {
        @stdio.stdin.read_all().text()
      } else {
        guard read_makefile(database.cwd, file, []) is Some((_, text)) else {
          raise missing_makefile(file, "make")
        }
        text
      }
      record_makefile(database, file)
      parse_makefile(text, database, file, 0, include_dirs~)
    }
  }
}
