///|
fn decode_escapes(text : String) -> (Bytes, Bool) {
  // Escapes are ASCII and can emit arbitrary bytes, including invalid UTF-8.
  let input = @utf8.encode(text)
  let out : Array[Byte] = []
  for i = 0; i < input.length(); {
    if input[i] != b'\\' || i + 1 == input.length() {
      out.push(input[i])
      continue i + 1
    }
    let code = input[i + 1]
    match code {
      b'c' => return (Bytes::from_array(out), true)
      b'x' | b'0'..<=b'7' => {
        let hex = code == b'x'
        let start = if hex || code == b'0' { i + 2 } else { i + 1 }
        let end = input.length().min(start + (if hex { 2 } else { 3 }))
        let mut j = start
        let mut value = 0
        while j < end {
          let digit = match input[j] {
            b'0'..<=b'7' => input[j].to_int() - b'0'.to_int()
            b'8' | b'9' if hex => input[j].to_int() - b'0'.to_int()
            b'a'..<=b'f' if hex => input[j].to_int() - b'a'.to_int() + 10
            b'A'..<=b'F' if hex => input[j].to_int() - b'A'.to_int() + 10
            _ => break
          }
          value = value * (if hex { 16 } else { 8 }) + digit
          j += 1
        }
        if hex && j == start {
          out.push(b'\\')
          out.push(b'x')
        } else {
          out.push(value.to_byte())
        }
        continue j
      }
      b'a' => out.push(b'\x07')
      b'b' => out.push(b'\b')
      b'e' => out.push(b'\x1b')
      b'f' => out.push(b'\x0c')
      b'n' => out.push(b'\n')
      b'r' => out.push(b'\r')
      b't' => out.push(b'\t')
      b'v' => out.push(b'\x0b')
      b'\\' => out.push(b'\\')
      _ => {
        out.push(b'\\')
        out.push(code)
      }
    }
    continue i + 2
  }
  (Bytes::from_array(out), false)
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--help"] {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if args is ["--version"] {
    @stdio.stdout.text.write("echo \{MODULE_VERSION}\n")
    return
  }
  let mut newline = true
  let mut escapes = false
  let mut index = 0
  let posix = @env.get_env_var("POSIXLY_CORRECT") is Some(_)
  let allow_options = !posix || args.get(0) == Some("-n")
  while allow_options && index < args.length() {
    let arg = args[index]
    if !arg.has_prefix("-") || arg == "-" {
      break
    }
    if !arg[1:].iter().all(c => c is ('n' | 'e' | 'E')) {
      break
    }
    for c in arg[1:] {
      match c {
        'n' => newline = false
        'e' => escapes = true
        'E' => escapes = false
        _ => ()
      }
    }
    index += 1
  }
  if escapes || posix {
    for operand_index in index..<args.length() {
      if operand_index > index {
        @stdio.stdout.text.write(" ")
      }
      let (output, operand_stopped) = decode_escapes(args[operand_index])
      @stdio.stdout.write(output)
      if operand_stopped {
        return
      }
    }
  } else {
    @stdio.stdout.text.write(args[index:].join(" "))
  }
  if newline {
    @stdio.stdout.text.write("\n")
  }
}
