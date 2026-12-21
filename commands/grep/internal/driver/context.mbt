///|
/// GNU accepts decimal context lengths within short-option groups, including -in3.
/// Leave attached and separate option values intact, particularly -e and -f.
fn context_args(
  args : ArrayView[String],
  specs : Array[@args.OptionSpec],
) -> Array[String] {
  let result : Array[String] = []
  let mut index = 0
  while index < args.length() {
    let arg = args[index]
    index += 1
    if arg == "--" {
      result.append(args[index - 1:])
      break
    }
    if arg == "-" || !arg.has_prefix("-") {
      result.push(arg)
      continue
    }
    let mut separate_value = false
    if arg.has_prefix("--") {
      result.push(arg)
      separate_value = arg != "--color" &&
        arg != "--colour" &&
        specs.any(s => s.takes_value && arg[2:] == s.name)
    } else {
      let mut start = 1
      let mut at = 1
      while at < arg.length() {
        let c = arg[at]
        if c is ('0'..<='9') {
          if start < at {
            result.push("-" + arg[start:at].to_owned())
          }
          let digits = at
          while at < arg.length() && arg[at] is ('0'..<='9') {
            at += 1
          }
          result.push("-C" + arg[digits:at].to_owned())
          start = at
        } else if specs.any(s => {
            s.takes_value && s.short is Some(ch) && ch.to_int() == c.to_int()
          }) {
          separate_value = at + 1 == arg.length()
          break
        } else {
          at += 1
        }
      }
      if start < arg.length() {
        result.push(if start == 1 { arg } else { "-" + arg[start:].to_owned() })
      }
    }
    if separate_value && index < args.length() {
      result.push(args[index])
      index += 1
    }
  }
  result
}
