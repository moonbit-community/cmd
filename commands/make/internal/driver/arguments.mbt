///|
fn value_option(spelling : String) -> Char? {
  for
    (name, short) in [
      ("file", 'f'),
      ("C", 'C'),
      ("W", 'W'),
      ("include-dir", 'I'),
      ("eval", 'E'),
      ("old-file", 'o'),
    ] {
    if metadata_option_matches(name, spelling) {
      return Some(short)
    }
  }
  None
}

///|
// GNU uses the same filename for ./name and name. Keep interior components
// intact: resolving .. here would skip missing directories and symlinks.
fn file_name(name : String) -> String {
  if !name.has_prefix("./") {
    return name
  }
  let mut rest = name[:]
  while rest.has_prefix("./") {
    rest = rest[2:].trim_start(chars="/")
  }
  if rest.is_empty() {
    name
  } else {
    rest.to_owned()
  }
}

///|
/// Split option clusters before the operand boundary. A required value remains
/// literal, including a filename equal to another option or to "--".
fn command_arguments(input : Array[String]) -> Array[String] {
  let result : Array[String] = []
  let mut i = 0
  while i < input.length() {
    let arg = input[i]
    if arg == "--" {
      result.append(input[i:])
      break
    }
    i += 1
    if arg.has_prefix("--") {
      let eq = arg.find("=").unwrap_or(arg.length())
      let name = arg[:eq].to_owned()
      if value_option(name) is Some(_) {
        result.push(name)
        if eq < arg.length() {
          result.push(arg[eq + 1:].to_owned())
        } else if input.get(i) is Some(value) {
          result.push(value)
          i += 1
        }
      } else {
        result.push(arg)
      }
    } else if arg.has_prefix("-") && arg.length() > 1 {
      for j in 1..<arg.length() {
        let opt = "-" + arg[j].unsafe_to_char().to_string()
        if value_option(opt) is Some(_) {
          result.push(opt)
          if j + 1 < arg.length() {
            result.push(arg[j + 1:].to_owned())
          } else if input.get(i) is Some(value) {
            result.push(value)
            i += 1
          }
          break
        }
        if arg[j]
          is ('e'
          | 'i'
          | 'q'
          | 'w'
          | 'n'
          | 's'
          | 'k'
          | 'S'
          | 'B'
          | 'd'
          | 'p'
          | 't'
          | 'L'
          | 'r'
          | 'R'
          | 'b'
          | 'm'
          | 'v'
          | 'h') {
          result.push(opt)
        } else {
          result.push("-" + arg[j:].to_owned())
          break
        }
      }
    } else {
      result.push(arg)
    }
  }
  result
}
