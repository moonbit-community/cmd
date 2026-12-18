///|
priv suberror ParameterError {
  ParameterError(String)
}

///|
priv struct Invocation {
  options : @args.ParsedArgs
  info : @listing.ZipInfo?
  names : @listing.NameCase
  conversion : Conversion
  archive : String?
  directory : String?
  includes : Array[String]
  excludes : Array[String]
  all_files : Bool
}

///|
priv enum Conversion {
  Binary
  Auto
  Text
}

///|
priv enum MemberList {
  Include
  AfterIncludes
  Exclude
  End
}

///|
// ZipInfo gives -l, -t, -h and -z different meanings from unzip.
// An explicit -h or -t alone suppresses rows unless members were requested.
fn zip_info(
  flags : ArrayView[String],
  filtered~ : Bool,
) -> @listing.ZipInfo raise {
  let mut format : @listing.Format? = None
  let mut header : Bool? = None
  let mut totals : Bool? = None
  let mut comment = false
  let mut decimal = false
  let mut insensitive = false
  for i, arg in flags {
    let mut enabled = true
    for ch in arg[if i == 0 { 2 } else { 1 }:] {
      match ch {
        '-' => {
          enabled = false
          continue
        }
        'M' | 'x' => ()
        '1' | '2' | 's' | 'm' | 'l' | 'v' =>
          format = if enabled {
            Some(
              match ch {
                '1' => NamesOnly
                '2' => Names
                's' => Short
                'm' => Medium
                _ => Long
              },
            )
          } else {
            None
          }
        'h' => header = Some(enabled)
        't' => totals = Some(enabled)
        'C' => insensitive = enabled
        'T' => decimal = enabled
        'z' => comment = enabled
        _ => raise ParameterError("unknown ZipInfo option: " + ch.to_string())
      }
      enabled = true
    }
  }
  let format = match format {
    Some(value) => value
    None if !filtered && (header == Some(true) || totals == Some(true)) =>
      Summary
    None => Short
  }
  let defaults = !filtered && format is (Short | Medium | Long)
  {
    format,
    header: !(format is NamesOnly) && header.unwrap_or(defaults),
    totals: !(format is NamesOnly) && totals.unwrap_or(defaults),
    comment: !(format is NamesOnly) && comment,
    decimal,
    insensitive,
  }
}

///|
fn parse_args(args : ArrayView[String]) -> Invocation raise {
  let info_mode = args.get(0) is Some(arg) && arg.has_prefix("-Z")
  let leading = []
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg == "--" {
      i += 1
      break
    }
    if arg == "-" || !arg.has_prefix("-") {
      break
    }
    i += 1
    if info_mode && arg is ("-ZI" | "-ZO" | "-I" | "-O") {
      guard args.get(i) is Some(charset) else {
        raise ParameterError("missing charset")
      }
      check_charset(charset)
      if leading.is_empty() {
        leading.push("-Z")
      }
      i += 1
      continue
    }
    leading.push(arg)
    if !info_mode {
      if !arg.has_prefix("--") &&
        arg.get_char(arg.length() - 1) is Some('I' | 'O' | 'P') &&
        !arg.contains("d") {
        guard args.get(i) is Some(value) else {
          raise ParameterError("missing option value")
        }
        leading.push(value)
        i += 1
        continue
      }
      // A short d consumes the rest of its cluster or the following argument.
      let separate = arg == "--directory" ||
        (!arg.has_prefix("--") && arg.find("d") == Some(arg.length() - 1))
      if separate {
        guard args.get(i) is Some(value) && !value.has_prefix("-") else {
          raise ParameterError(
            "must specify directory to which to extract with -d option",
          )
        }
        leading.push(value)
        i += 1
      }
    }
  }
  let info = if info_mode {
    Some(zip_info(leading, filtered=i + 1 < args.length()))
  } else {
    None
  }
  let options = @args.parse(
    if info_mode {
      []
    } else {
      leading
    },
    option_specs(),
  )
  for charset in options.values("charset") {
    check_charset(charset)
  }
  for key in options.order {
    if key
      is ("permissions"
      | "ownership"
      | "archive-time"
      | "control"
      | "parent"
      | "legacy") {
      raise ParameterError("unsupported extraction option: " + key)
    }
  }
  let mut directory = options.last_value("directory")
  if options.values("directory").length() > 1 {
    raise ParameterError(
      "-d option used more than once (only one exdir allowed)",
    )
  }
  let archive = args.get(i)
  let includes = []
  let excludes = []
  let first = i + 1
  let mut all_files = first >= args.length()
  let mut list : MemberList = if info_mode && leading.contains("-Zx") {
    Exclude
  } else {
    Include
  }
  i = first
  while i < args.length() {
    let arg = args[i]
    if directory is None && arg.has_prefix("-d") {
      let leading_directory = i == first
      if arg == "-d" {
        i += 1
        guard args.get(i) is Some(value) else {
          raise ParameterError(
            "must specify directory to which to extract with -d option",
          )
        }
        directory = Some(value)
      } else {
        directory = Some(arg[2:].to_owned())
      }
      if leading_directory {
        all_files = i + 1 == args.length()
      } else {
        list = if list is Exclude { End } else { AfterIncludes }
      }
    } else {
      match list {
        Include | AfterIncludes if arg == "-x" => list = Exclude
        Include => includes.push(arg)
        Exclude => excludes.push(arg)
        AfterIncludes | End => ()
      }
    }
    i += 1
  }
  let mut names : @listing.NameCase = Original
  let mut conversion : Conversion = Binary
  for option in options.order {
    match option {
      "text" => conversion = if conversion is Binary { Auto } else { Text }
      "binary" => conversion = Binary
      "lowercase" => names = if names is Original { Legacy } else { Lower }
      _ => ()
    }
  }
  if options.order.filter(name => name == "unicode").length() == 1 {
    names = Escape(names)
  }
  {
    options,
    info,
    names,
    conversion,
    archive,
    directory,
    includes,
    excludes,
    all_files,
  }
}

///|
fn check_charset(charset : String) -> Unit raise ParameterError {
  guard charset.to_upper() is ("UTF-8" | "UTF8") else {
    raise ParameterError("only UTF-8 is available")
  }
}
