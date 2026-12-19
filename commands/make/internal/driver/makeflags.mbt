///|
fn job_count(value : StringView) -> Int32? {
  guard !value.is_empty() && value.iter().all(c => c.is_ascii_digit()) else {
    return None
  }
  let count = @string.parse_int(value, radix=10) catch { _ => return None }
  if count > 0 {
    Some(count)
  } else {
    None
  }
}

///|
fn serial_child_flags(value : String) -> String raise MakeError {
  let inherited = parse_makeflags(value)
  let flags : Array[String] = []
  let assignments : Array[String] = []
  for argument in inherited.options {
    if !argument.has_prefix("-j") && !argument.has_prefix("--jobs") {
      flags.push(argument)
    }
  }
  for (name, operator, value) in inherited.assignments {
    assignments.push(name + operator + value)
  }
  flags.push("-j1")
  if !assignments.is_empty() {
    flags.push("--")
    flags.append(assignments)
  }
  flags.map(escape_makeflag).join(" ")
}

///|
fn apply_makefile_flags(
  settings : Settings,
  arguments : Array[String],
) -> Settings raise MakeError {
  let mut jobs = settings.jobs
  let mut silent = settings.silent
  let mut dry_run = settings.dry_run
  let mut question = settings.question
  let mut ignore_errors = settings.ignore_errors
  let mut always_make = settings.always_make
  let mut keep_going = settings.keep_going
  for argument in arguments {
    match argument {
      "-s" | "--silent" | "--quiet" => silent = true
      "--no-silent" => silent = false
      "-n" | "--just-print" | "--dry-run" | "--recon" => dry_run = true
      "-B" | "--always-make" => always_make = true
      "-k" | "--keep-going" => keep_going = true
      "-S" | "--stop" | "--no-keep-going" => keep_going = false
      "-q" | "--question" => question = true
      "-i" | "--ignore-errors" => ignore_errors = true
      "-w" | "--print-directory" => settings.output.enabled = true
      "--no-print-directory" => settings.output.enabled = false
      "-b" | "-m" | "-e" | "--environment-overrides" => ()
      value if value.has_prefix("-I") ||
        value.has_prefix("--include-dir=") ||
        value.has_prefix("--eval=") => ()
      "-j" | "--jobs" => jobs = 0
      value if value.has_prefix("-j") || value.has_prefix("--jobs=") => {
        guard job_count(value[if value.has_prefix("--") { 7 } else { 2 }:])
          is Some(n) else {
          raise MakeError("MAKEFLAGS jobs requires a positive integer")
        }
        jobs = n
      }
      value if @syntax.parse_assignment(value) is Some(_) => ()
      _ => raise MakeError("unsupported MAKEFLAGS option '\{argument}'")
    }
  }
  {
    ..settings,
    jobs,
    silent,
    dry_run,
    always_make,
    keep_going,
    question,
    ignore_errors,
  }
}

///|
fn makeflag_words(value : String) -> Array[String] raise MakeError {
  let words : Array[String] = []
  let word = StringBuilder()
  let mut escaped = false
  for char in value {
    if escaped {
      word.write_char(char)
      escaped = false
    } else if char == '\\' {
      escaped = true
    } else if char is (' ' | '\t' | '\n') {
      if !word.is_empty() {
        words.push(word.to_string())
        word.reset()
      }
    } else {
      word.write_char(char)
    }
  }
  if escaped {
    raise MakeError("MAKEFLAGS ends with an incomplete escape")
  }
  if !word.is_empty() {
    words.push(word.to_string())
  }
  words
}

///|
fn escape_makeflag(value : String) -> String {
  let result = StringBuilder()
  for char in value {
    if char is ('\\' | ' ' | '\t' | '\n') {
      result.write_char('\\')
    }
    result.write_char(char)
  }
  result.to_string()
}

///|
priv struct MakeFlags {
  options : Array[String]
  assignments : Array[(String, String, String)]
  authentication : String?
}

///|
fn parse_makeflags(value : String) -> MakeFlags raise MakeError {
  let words = makeflag_words(value)
  let options = []
  let assignments = []
  let mut authentication = None
  let mut after_separator = false
  let mut index = 0
  while index < words.length() {
    let word = words[index]
    if word == "--" {
      after_separator = true
    } else if !after_separator &&
      word is ("-I" | "-E" | "--include-dir" | "--eval") {
      index += 1
      guard words.get(index) is Some(value) else {
        raise MakeError("\{word} requires a value")
      }
      options.push(
        (if word == "-I" || word == "--include-dir" { "-I" } else { "--eval=" }) +
        value,
      )
    } else if !after_separator && word.has_prefix("-I") {
      options.push(word)
    } else if !after_separator && word.has_prefix("-E") {
      options.push("--eval=" + word[2:].to_owned())
    } else if after_separator || (word.contains("=") && !word.has_prefix("--")) {
      guard @syntax.parse_assignment(word) is Some(assignment) else {
        raise MakeError("invalid inherited variable assignment")
      }
      assignments.push(assignment)
    } else if word.has_prefix("--jobserver-auth=") {
      authentication = Some(word[17:].to_owned())
    } else if word == "--jobserver-auth" {
      index += 1
      guard words.get(index) is Some(value) else {
        raise MakeError("--jobserver-auth requires a value")
      }
      authentication = Some(value)
    } else if word == "--no-builtin-rules" || word == "--no-builtin-variables" {
      ()
    } else if word == "--jobs" &&
      words.get(index + 1) is Some(value) &&
      job_count(value) is Some(_) {
      options.push("-j" + value)
      index += 1
    } else if word.has_prefix("--") {
      options.push(word)
    } else if word != "" {
      let flags = if word.has_prefix("-") { word[1:].to_owned() } else { word }
      let chars = flags.iter().collect()
      let mut cursor = 0
      while cursor < chars.length() {
        let char = chars[cursor]
        if char == 'j' {
          let number = String::from_array(chars[cursor + 1:])
          if number != "" {
            options.push("-j" + number)
          } else if words.get(index + 1) is Some(value) &&
            job_count(value) is Some(_) {
            options.push("-j" + value)
            index += 1
          } else {
            options.push("-j")
          }
          break
        } else if char
          is ('k' | 's' | 'n' | 'B' | 'S' | 'b' | 'm' | 'q' | 'e' | 'i' | 'w') {
          options.push("-" + char.to_string())
        } else if char is ('r' | 'R') {
          ()
        } else {
          raise MakeError("unsupported inherited make flag '\{char}'")
        }
        cursor += 1
      }
    }
    index += 1
  }
  { options, assignments, authentication, }
}
