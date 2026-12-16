///|
/// Translate the shared regular subset before choosing the byte or UTF-8 engine.
/// Reject constructs whose backtracking semantics cannot be represented.
fn perl_pattern(pattern : String) -> String raise GrepError {
  let out = StringBuilder()
  let mut bracket = false
  let mut escaped = false
  let mut previous = '\u0000'
  for ch in pattern {
    if escaped {
      escaped = false
      match ch {
        'd' | 's' | 'w' | 'D' | 'S' | 'W' => {
          let chars = match ch {
            'd' | 'D' => "0-9"
            'w' | 'W' => "a-zA-Z0-9_"
            _ => " \t\n\r\u000b\u000c"
          }
          let negate = ch is ('D' | 'S' | 'W')
          if bracket && negate {
            raise GrepError("unsupported negated Perl class inside brackets")
          }
          if !bracket {
            out.write_string(if negate { "[^" } else { "[" })
          }
          out.write_string(chars)
          if !bracket {
            out.write_char(']')
          }
        }
        't' => out.write_char('\t')
        'n' => out.write_char('\n')
        'r' => out.write_char('\r')
        'b' | 'B' if !bracket => {
          out.write_char('\\')
          out.write_char(ch)
        }
        'a'..<='z' | 'A'..<='Z' | '0'..<='9' =>
          raise GrepError("unsupported Perl escape: \\\{ch}")
        _ => {
          out.write_char('\\')
          out.write_char(ch)
        }
      }
      previous = '\u0000'
    } else if ch == '\\' {
      escaped = true
    } else {
      if !bracket &&
        (
          (ch == '?' && previous == '(') ||
          (ch is ('?' | '+') && previous is ('*' | '+' | '?' | '}')) ||
          ch == '|'
        ) {
        raise GrepError("unsupported Perl regular expression construct")
      }
      if ch == '[' {
        bracket = true
      }
      if ch == ']' {
        bracket = false
      }
      out.write_char(ch)
      previous = ch
    }
  }
  if escaped {
    raise GrepError("trailing backslash")
  }
  out.to_string()
}
