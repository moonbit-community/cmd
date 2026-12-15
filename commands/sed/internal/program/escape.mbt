///|
priv enum EscapeContext {
  Text
  TranslationText(UInt16)
  Regex(Bool)
  ReplacementText
}

///|
// The closing bracket can be literal at the start or part of a class name.
fn bracket_end(text : String, start : Int32) -> Int32 {
  let mut i = start
  if i < text.length() && text[i] == '^' {
    i += 1
  }
  if i < text.length() && text[i] == ']' {
    i += 1
  }
  while i < text.length() {
    if text[i] == ']' {
      return i + 1
    }
    if text[i] == '[' &&
      i + 1 < text.length() &&
      text[i + 1] is (':' | '=' | '.') {
      let marker = text[i + 1]
      i += 2
      while i + 1 < text.length() && !(text[i] == marker && text[i + 1] == ']') {
        i += 1
      }
      i += 2
    } else {
      i += 1
    }
  }
  text.length()
}

///|
fn normalize(text : String, context : EscapeContext) -> String {
  if !text.contains("\\") {
    return text
  }
  let out = StringBuilder()
  let mut i = 0
  while i < text.length() {
    let byte = text[i].to_int()
    i += 1
    if byte == 91 && context is Regex(false) {
      let end = bracket_end(text, i)
      out.write_view(text[i - 1:end])
      i = end
      continue
    }
    if byte != 92 || i == text.length() {
      out.write_char(byte.unsafe_to_char())
      continue
    }
    let escape = text[i]
    i += 1
    let value = match escape {
      c if context is TranslationText(delimiter) && c == delimiter => c.to_int()
      'a' => 7
      'f' => 12
      'n' => 10
      'r' => 13
      't' => 9
      'v' => 11
      'c' if i < text.length() => {
        let ch = text[i].to_int().unsafe_to_char().to_ascii_uppercase()
        i += 1
        ch.to_int() ^ 64
      }
      'o' | 'x' | 'd' => {
        let base = match escape {
          'o' => 8
          'x' => 16
          _ => 10
        }
        let start = i
        let mut n = 0
        while i < text.length() && i - start < (if base == 16 { 2 } else { 3 }) {
          let digit = match text[i] {
            '0'..<='9' as c => c.to_int() - 48
            'a'..<='f' as c => c.to_int() - 87
            'A'..<='F' as c => c.to_int() - 55
            _ => break
          }
          if digit >= base {
            break
          }
          n = n * base + digit
          i += 1
        }
        if start == i {
          escape.to_int()
        } else {
          if context is ReplacementText && (n & 255) is (38 | 92) {
            out.write_char('\\')
          }
          n & 255
        }
      }
      c => {
        if context is (Regex(_) | ReplacementText) && c != '\n' {
          out.write_char('\\')
        }
        c.to_int()
      }
    }
    out.write_char(value.unsafe_to_char())
  }
  out.to_string()
}
