///|
priv enum OperandMode {
  Input
  Strings
  Values
}

///|
priv struct Arguments {
  flags : Array[String]
  mut filter : String?
  inputs : Array[InputSource]
  named : Map[String, Json]
  positional : Array[Json]
}

///|
fn argument_error(message : String) -> ArgError {
  ArgError(
    "jq: " +
    message +
    "\nUse jq --help for help with command-line options,\nor see the jq manpage, or online docs at https://jqlang.org",
  )
}

///|
fn json_argument(value : String, option : String) -> Json raise ArgError {
  @json.parse(value) catch {
    _ => raise argument_error("invalid JSON text passed to " + option)
  }
}

///|
async fn read_data_file(path : String, raw~ : Bool) -> Json {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  if file.kind() is Directory {
    raise ArgError("Could not open \{path}: It's a directory")
  }
  if raw {
    return Json::string(@utf8.decode_lossy(file.read_all().binary()))
  }
  let parser = StreamInput::new(file)
  let values : Array[Json] = []
  while parser.next_json() is Some(value) {
    values.push(value)
  }
  Json::array(values)
}

///|
async fn file_argument(option : String, name : String, path : String) -> Json {
  read_data_file(path, raw=option == "--rawfile") catch {
    error => {
      let reason = match error {
        StreamError(message, line, column) =>
          "\{message} at line \{line}, column \{column}"
        ArgError(message) => message
        @os_error.OSError(_) as e if e.is_ENOENT() =>
          "Could not open \{path}: No such file or directory"
        @os_error.OSError(_) as e if e.is_ENOTDIR() =>
          "Could not open \{path}: Not a directory"
        @os_error.OSError(_) as e if e.is_EACCES() =>
          "Could not open \{path}: Permission denied"
        _ => "Could not open \{path}: \{error}"
      }
      raise ArgError("jq: Bad JSON in \{option} \{name} \{path}: \{reason}")
    }
  }
}

///|
async fn prepare_args(args : ArrayView[String]) -> Arguments {
  let result : Arguments = {
    flags: [],
    filter: None,
    inputs: [],
    named: {},
    positional: [],
  }
  let mut mode = Input
  let mut literal = false
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    index += 1
    // jq only treats '-' followed by a letter or '-' as an option.
    if literal ||
      !arg.has_prefix("-") ||
      arg.length() < 2 ||
      !(arg[1] is ('-' | 'A'..<='Z' | 'a'..<='z')) {
      if result.filter is None {
        result.filter = Some(arg)
      } else {
        match mode {
          Input =>
            result.inputs.push(if arg == "-" { Stdin } else { File(arg) })
          Strings => result.positional.push(Json::string(arg))
          Values => result.positional.push(json_argument(arg, "--jsonargs"))
        }
      }
      continue
    }
    match arg {
      "--" => literal = true
      "--args" => mode = Strings
      "--jsonargs" => mode = Values
      "--arg" | "--argjson" | "--rawfile" | "--slurpfile" => {
        guard index + 1 < args.length() else {
          let parameter = match arg {
            "--arg" => "value"
            "--argjson" => "text"
            _ => "filename"
          }
          raise argument_error(
            "\{arg} takes two parameters (e.g. \{arg} varname \{parameter})",
          )
        }
        let name = args[index]
        let value = args[index + 1]
        index += 2
        if !result.named.contains(name) {
          result.named[name] = match arg {
            "--arg" => Json::string(value)
            "--argjson" => json_argument(value, arg)
            _ => file_argument(arg, name, value)
          }
        }
      }
      _ => {
        if ["--arg=", "--argjson=", "--rawfile=", "--slurpfile="].any(prefix => {
            arg.has_prefix(prefix)
          }) {
          raise argument_error("Unknown option " + arg)
        }
        result.flags.push(arg)
        if arg == "--help" || arg == "-h" {
          break
        }
        let library_argument = !arg.has_prefix("--") &&
          arg.find("L") == Some(arg.length() - 1)
        if index < args.length() &&
          (arg == "--indent" || arg == "--library-path" || library_argument) {
          result.flags.push(args[index])
          index += 1
        }
      }
    }
  }
  if result.inputs.is_empty() {
    result.inputs.push(Stdin)
  }
  result
}
