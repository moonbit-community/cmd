///|
priv struct Invocation {
  trace : Bool
  profile : String?
  csv : Bool
  encoding : @streams.Encoding
  exec : Bool
  sandbox : @streams.Sandbox?
  program : String
  assignments : Array[(String, String)]
  operands : Array[String]
}

///|
fn assignment(text : String) -> (String, String)? {
  guard text.split_once("=") is Some((key, value)) else { return None }
  guard !key.is_empty() else { return None }
  for i, ch in key {
    guard (ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      ch == '_' ||
      (i > 0 && ch >= '0' && ch <= '9') else {
      return None
    }
  }
  Some((key.to_owned(), value.to_owned()))
}

///|
priv enum Action {
  Copyright
  Listing(String, String)
  Messages(String)
  Help
  Version
  Run(Invocation)
}

///|
priv enum ProgramSource {
  Text(String)
  File(String)
  Include(String)
}

///|
// -E stops option scanning after its file. With -f or -e an unknown option
// also stops scanning and is passed through to the program in ARGV.
async fn invocation(args : ArrayView[String]) -> Action {
  let specs = option_specs()
  let assignments = []
  let sources : Array[ProgramSource] = []
  let mut encoding : @streams.Encoding = Utf8
  let mut csv = false
  let mut exec = false
  let mut restrict = false
  let mut has_program = false
  let mut traditional = false
  let mut lint = None
  let mut trace = false
  let mut profile = None
  let mut listing = None
  let mut messages = false
  let mut i = 0
  outer~: while i < args.length() && !exec {
    let arg = args[i]
    if arg == "--" {
      i += 1
      break outer~
    }
    if arg == "-" || !arg.has_prefix("-") {
      break outer~
    }
    i += 1
    let mut rest = arg[1:]
    while !rest.is_empty() {
      let via_w = rest[0] == 'W'
      let long = via_w || rest[0] == '-'
      if long {
        rest = rest[1:]
        if via_w && rest.is_empty() {
          guard i < args.length() else { raise Failure("missing option value") }
          rest = args[i][:]
          i += 1
        }
      }
      let end = if long { rest.find("=").unwrap_or(rest.length()) } else { 1 }
      let key = rest[:end]
      let found = if long {
        let matches = specs.filter(s => {
          s.name != "awk-option" && s.name.has_prefix(key)
        })
        if matches.iter().find_first(s => s.name[:] == key) is Some(exact) {
          Some(exact)
        } else if matches is [only] {
          Some(only)
        } else {
          None
        }
      } else {
        specs
        .iter()
        .find_first(spec => spec.short == Some(key[0].to_int().unsafe_to_char()))
      }
      guard found is Some(spec) else {
        if via_w {
          @stdio.stderr.text.write(
            "awk: option `-W \{rest}' unrecognized, ignored\n",
          )
          break
        }
        guard has_program else {
          raise Failure(@args.with_help_hint("awk", "unknown option '\{arg}'"))
        }
        i -= 1
        break outer~
      }
      rest = rest[end:]
      let value = if spec.takes_value {
        if !rest.is_empty() {
          let value = if long { rest[1:].to_owned() } else { rest.to_owned() }
          rest = ""
          value
        } else if spec.name
          is ("lint" | "profile" | "pretty-print" | "debug" | "dump-variables") {
          ""
        } else {
          guard i < args.length() else { raise Failure("missing option value") }
          i += 1
          args[i - 1]
        }
      } else {
        if long && !rest.is_empty() {
          raise Failure("unexpected option value")
        }
        ""
      }
      match spec.name {
        "help" => return Help
        "version" => return Version
        "copyright" => return Copyright
        "posix" | "traditional" => traditional = true
        "lint" | "lint-old" => {
          guard value is ("" | "fatal" | "invalid" | "no-ext") else {
            raise Failure("invalid lint mode: " + value)
          }
          lint = Some(value)
        }
        "trace" => trace = true
        "gen-pot" => messages = true
        "pretty-print" =>
          listing = Some(if value == "" { "awkprof.out" } else { value })
        "profile" =>
          profile = Some(if value == "" { "awkprof.out" } else { value })
        "optimize" | "no-optimize" | "use-lc-numeric" => ()
        "bignum" | "debug" | "dump-variables" | "non-decimal-data" | "load" =>
          raise Failure(
            "--" + spec.name + " is unavailable in the MoonBit evaluator",
          )
        "field-separator" => assignments.push(("FS", value))
        "assign" => {
          guard assignment(value) is Some(pair) else {
            raise Failure("expected NAME=VALUE: " + value)
          }
          assignments.push(pair)
        }
        "csv" => csv = true
        "sandbox" => restrict = true
        "characters-as-bytes" => encoding = Bytewise
        "include" => sources.push(Include(value))
        "source" => {
          sources.push(Text(value))
          has_program = true
        }
        "file" | "exec" => {
          sources.push(File(value))
          exec = spec.name == "exec"
          has_program = true
        }
        // The evaluator always enables interval expressions.
        "re-interval" => ()
        _ => raise Failure("unknown option")
      }
    }
  }
  if !has_program {
    guard i < args.length() else { raise Failure("missing program") }
    sources.push(Text(args[i]))
    i += 1
  }
  let operands = args[i:].map(arg => encoding.argument(arg))
  let program = load_program(sources, encoding)
  let file_hooks = (traditional || lint is Some(_)) &&
    program
    .split("\n")
    .any(line => {
      let line = line.trim_start()
      ["BEGINFILE", "ENDFILE"].any(keyword => {
        line.strip_prefix(keyword) is Some(tail) &&
        (tail.trim_start().has_prefix("{") || tail.trim().is_empty())
      })
    })
  if traditional && (csv || sources.any(s => s is Include(_)) || file_hooks) {
    raise Failure("GNU extensions are unavailable in compatibility mode")
  }
  if lint is Some(mode) {
    let warning = if program.trim().is_empty() {
      Some("empty program")
    } else if mode != "invalid" && mode != "no-ext" && file_hooks {
      Some("file hooks are a GNU extension")
    } else {
      None
    }
    if warning is Some(reason) {
      if mode == "fatal" {
        raise Failure(reason)
      }
      @stdio.stderr.text.write("awk: warning: \{reason}\n")
    }
  }
  if messages {
    return Messages(program)
  }
  if listing is Some(path) {
    ignore(@awk.new_session(program))
    return Listing(path, program)
  }
  let sandbox : @streams.Sandbox? = if restrict {
    // The evaluator has no instruction locations. A single source line has
    // an unambiguous location even when the failure occurs in a callback.
    let location = if program.trim_end(chars="\n").contains("\n") {
      ""
    } else {
      match sources {
        [Text(_)] => "cmd. line:1: "
        [File(name)] => name + ":1: "
        _ => ""
      }
    }
    Some({ inputs: Set::from_array(operands), location, })
  } else {
    None
  }
  Run({
    encoding,
    csv,
    exec,
    sandbox,
    program,
    assignments,
    operands,
    trace,
    profile,
  })
}
