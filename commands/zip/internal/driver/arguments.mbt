///|
priv enum Method {
  Stored
  Deflate
  Bzip2
}

///|
priv suberror ZipFailure {
  ZipFailure(Int32, String)
}

///|
fn zip_arguments(args : ArrayView[String]) -> @cli.ParsedArgs raise {
  let normalized = []
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    i += 1
    if arg == "--" {
      normalized.push(arg)
      normalized.append(args[i:])
      break
    }
    if arg == "-" || !arg.has_prefix("-") {
      normalized.push(arg)
      continue
    }
    let mut filter : String? = None
    let mut attached : String? = None
    if arg.has_prefix("--") {
      match arg {
        "--include" | "--exclude" => filter = Some(arg)
        _ if arg.has_prefix("--include=") || arg.has_prefix("--exclude=") => {
          let (key, value) = arg.split_once("=").unwrap()
          filter = Some(key.to_owned())
          attached = Some(value.to_owned())
        }
        _ => {
          normalized.push(arg)
          if arg == "--unzip-command" ||
            arg == "--compression-method" ||
            arg == "--suffixes" {
            if i < args.length() {
              normalized.push(args[i])
              i += 1
            } else if arg == "--suffixes" {
              raise missing_suffixes("suffixes")
            }
          }
          continue
        }
      }
    } else {
      let mut j = 1
      while j < arg.length() {
        if arg[j:].has_prefix("sf") || arg[j:].has_prefix("MM") {
          normalized.push(
            if arg[j] == 's' {
              "--show-files"
            } else {
              "--must-match"
            },
          )
          j += 1
        } else if arg[j:].has_prefix("TT") || arg[j] == 'Z' || arg[j] == 'n' {
          let (option, start) = match arg[j] {
            'T' => ("--unzip-command", j + 2)
            'n' => ("--suffixes", j + 1)
            _ => ("--compression-method", j + 1)
          }
          if start < arg.length() {
            normalized.push(option + "=" + arg[start:].to_owned())
          } else {
            normalized.push(option)
            if i < args.length() {
              normalized.push(args[i])
              i += 1
            } else if option == "--suffixes" {
              raise missing_suffixes("n")
            }
          }
          break
        } else if arg[j] == 'i' || arg[j] == 'x' {
          filter = Some(if arg[j] == 'i' { "--include" } else { "--exclude" })
          if j + 1 < arg.length() {
            attached = Some(arg[j + 1:].to_owned())
          }
          break
        } else {
          normalized.push("-" + arg[j:j + 1].to_owned())
        }
        j += 1
      }
    }
    if filter is Some(option) {
      if attached is Some(value) {
        normalized.push(option + "=" + value)
        continue
      }
      let start = i
      while i < args.length() && !args[i].has_prefix("-") && args[i] != "@" {
        normalized.push(option + "=" + args[i])
        i += 1
      }
      if i == start {
        let detail = if option == "--include" {
          "i' (include only files matching patterns)"
        } else {
          "x' (exclude files matching patterns)"
        }
        raise ZipFailure(
          16,
          "\nzip error: Invalid command arguments (option '" +
          detail +
          " requires a value)\n",
        )
      }
      if args.get(i) == Some("@") {
        i += 1
      }
    }
  }
  @cli.parse(normalized, option_specs())
}

///|
fn missing_suffixes(spelling : String) -> ZipFailure {
  ZipFailure(
    16,
    "\nzip error: Invalid command arguments (option '" +
    spelling +
    "' (suffixes to not compress: .gz:.zip) requires a value)\n",
  )
}

///|
fn stored_suffixes(value : String?, level : Int32) -> Array[String] {
  if level == 9 {
    return []
  }
  match value {
    None => [".Z", ".zip", ".zoo", ".arc", ".lzh", ".arj"]
    Some(":" | ";") => []
    Some(text) =>
      text
      .replace_all(old=";", new=":")
      .split(":")
      .map(s => s.to_owned())
      .collect()
  }
}

///|
async fn read_names() -> Array[String] {
  let names = []
  while @stdio.stdin.text.read_until("\n") is Some(line) {
    let name = line.strip_suffix("\r").unwrap_or(line[:])
    if !name.is_empty() {
      names.push(name.to_owned())
    }
  }
  names
}
