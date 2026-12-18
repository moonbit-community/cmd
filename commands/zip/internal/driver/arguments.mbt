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
fn zip_arguments(args : ArrayView[String]) -> @args.ParsedArgs raise {
  let normalized = []
  let displays : Set[String] = Set([])
  fn display(name : String, enabled : Bool) -> Unit {
    if enabled {
      displays.insert(name)
    } else {
      displays.remove(name)
    }
  }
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
      if arg.has_prefix("--display-") {
        let plain = arg.strip_suffix("-").unwrap_or(arg[:])
        if plain
          is ("--display-bytes"
          | "--display-counts"
          | "--display-usize"
          | "--display-volume") {
          display(plain.to_owned(), plain.length() == arg.length())
          continue
        }
      }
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
            arg == "--suffixes" ||
            arg == "--from-date" ||
            arg
            is ("--before-date"
            | "--output-file"
            | "--temp-path"
            | "--password"
            | "--split-size"
            | "--logfile-path"
            | "--unicode"
            | "--dot-size") {
            if i < args.length() {
              normalized.push(args[i])
              i += 1
            } else {
              missing_value(arg, arg[2:].to_owned())
            }
          }
          continue
        }
      }
    } else {
      let mut j = 1
      while j < arg.length() {
        let pair = arg[j:(j + 2).min(arg.length())]
        let flag = match pair {
          "sf" => "--show-files"
          "MM" => "--must-match"
          "db" => "--display-bytes"
          "dc" => "--display-counts"
          "du" => "--display-usize"
          "dv" => "--display-volume"
          "ll" => "--from-crlf"
          "mm" => "--must-match"
          "DF" => "--difference-archive"
          "FF" => "--fixfix"
          "FI" => "--fifo"
          "FS" => "--filesync"
          "RE" => "--regex"
          "dd" => "--display-dots"
          "dg" => "--display-globaldots"
          "fz" => "--force-zip64"
          "la" => "--log-append"
          "li" => "--log-info"
          "nw" => "--no-wild"
          "sU" => "--show-just-unicode"
          "sb" => "--split-bell"
          "sc" => "--show-command"
          "sd" => "--show-debug"
          "so" => "--show-options"
          "sp" => "--split-pause"
          "su" => "--show-unicode"
          "sv" => "--split-verbose"
          "ws" => "--wild-stop-dirs"
          // These are logging options. Never reinterpret -lf as -l followed
          // by -fd, or -li as line conversion plus an include filter.
          "lf" if j + 2 < arg.length() =>
            raise ZipFailure(
              16,
              "\nzip error: Invalid command arguments (unsupported logging option -\{pair})\n",
            )
          "fd" => "--force-descriptors"
          "h2" => "--more-help"
          _ => ""
        }
        if !flag.is_empty() {
          j += 1
          if flag.has_prefix("--display-") {
            let enabled = j + 1 == arg.length() || arg[j + 1] != '-'
            display(flag, enabled)
            if !enabled {
              j += 1
            }
          } else {
            normalized.push(flag)
          }
        } else if pair is ("TT" | "lf" | "ds" | "UN") ||
          arg[j] is ('Z' | 'n' | 't' | 'O' | 'P' | 'b' | 's') {
          let (option, start) = match arg[j] {
            'U' => ("--unicode", j + 2)
            'l' => ("--logfile-path", j + 2)
            'd' => ("--dot-size", j + 2)
            'O' => ("--output-file", j + 1)
            'P' => ("--password", j + 1)
            'b' => ("--temp-path", j + 1)
            's' => ("--split-size", j + 1)
            'T' => ("--unzip-command", j + 2)
            'n' => ("--suffixes", j + 1)
            't' if pair == "tt" => ("--before-date", j + 2)
            't' => ("--from-date", j + 1)
            _ => ("--compression-method", j + 1)
          }
          if start < arg.length() {
            normalized.push(option + "=" + arg[start:].to_owned())
          } else {
            normalized.push(option)
            if i < args.length() {
              normalized.push(args[i])
              i += 1
            } else {
              missing_value(option, arg[j:start].to_owned())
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
          normalized.push(
            if arg[j] is ('H' | '?') {
              "--help"
            } else {
              "-" + arg[j:j + 1].to_owned()
            },
          )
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
  @args.parse([..displays, ..normalized], option_specs())
}

///|
fn missing_value(option : String, spelling : String) -> Unit raise ZipFailure {
  let detail = match option {
    "--from-date" => "exclude before date"
    "--before-date" => "include before date"
    "--suffixes" => "suffixes to not compress: .gz:.zip"
    _ => return
  }
  raise ZipFailure(
    16,
    "\nzip error: Invalid command arguments (option '\{spelling}' (\{detail}) requires a value)\n",
  )
}

///|
// Info-ZIP accepts up to the specified number of decimal digits per field
// and compares DOS calendar fields, including day 31 in a shorter month.
fn date_bound(value : String, flag : String) -> Int32 raise ZipFailure {
  let invalid = ZipFailure(
    16,
    "\nzip error: Invalid command arguments (invalid date entered for -\{flag} option - use mmddyyyy or yyyy-mm-dd)\n",
  )
  let mut i = 0
  fn number(width : Int32) -> Int32 raise ZipFailure {
    let start = i
    let mut n = 0
    while i < value.length() && i - start < width && value[i] is ('0'..<='9') {
      n = n * 10 + value[i].to_int() - 48
      i += 1
    }
    guard i != start else { raise invalid }
    n
  }
  let (year, month, day) = if value.find("-") is Some(pos) && pos <= 4 {
    let year = number(4)
    guard i == pos else { raise invalid }
    i += 1
    let month = number(2)
    guard i < value.length() && value[i] == '-' else { raise invalid }
    i += 1
    (year, month, number(2))
  } else {
    let month = number(2)
    let day = number(2)
    (number(4), month, day)
  }
  guard month is (1..<=12) && day is (1..<=31) else { raise invalid }
  @inputs.dos_day(year, month, day)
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
