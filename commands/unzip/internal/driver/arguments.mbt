///|
priv suberror ParameterError {
  ParameterError(String)
}

///|
priv struct Invocation {
  options : @cli.ParsedArgs
  archive : String?
  directory : String?
  includes : Array[String]
  excludes : Array[String]
  all_files : Bool
}

///|
priv enum MemberList {
  Include
  AfterIncludes
  Exclude
  End
}

///|
fn parse_args(args : ArrayView[String]) -> Invocation raise {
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
    if leading.is_empty() && arg is ("-Z1" | "-Z1C" | "-ZC1") {
      leading.push("--names")
      if arg != "-Z1" {
        leading.push("-C")
      }
    } else {
      leading.push(arg)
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
  let options = @cli.parse(leading, option_specs())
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
  let mut list : MemberList = Include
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
  { options, archive, directory, includes, excludes, all_files, }
}
