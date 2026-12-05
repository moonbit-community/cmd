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
      if ["file", "C", "W"].any(id => metadata_option_matches(id, name)) {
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
        if arg[j] is ('f' | 'C' | 'W') {
          result.push(opt)
          if j + 1 < arg.length() {
            result.push(arg[j + 1:].to_owned())
          } else if input.get(i) is Some(value) {
            result.push(value)
            i += 1
          }
          break
        }
        if arg[j] is ('n' | 's' | 'k' | 'S' | 'B' | 'b' | 'm' | 'v' | 'h') {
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
