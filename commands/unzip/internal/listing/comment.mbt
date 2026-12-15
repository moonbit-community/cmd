///|
pub async fn print_comment(comment : BytesView) -> Unit {
  let out = @buffer.Buffer()
  // DISPLAY in Info-ZIP removes carriage returns and filters terminal escapes.
  for block = 0; block < comment.length(); block = block + 8192 {
    for byte in comment[block:(block + 8192).min(comment.length())] {
      match byte {
        b'\x00' => break
        b'\r' | b'\x13' => ()
        b'\x1b' => out.write_bytesview(b"^[")
        _ => out.write_byte(byte)
      }
    }
  }
  if out.length() > 0 {
    let bytes = out.to_bytes()
    @stdio.stdout.write(bytes)
    if bytes[bytes.length() - 1] != b'\n' {
      @stdio.stdout.text.write("\n")
    }
  }
}

///|
// Info-ZIP quotes C0 controls in displayed member names only. Keep the
// original text for pattern matching and filesystem validation.
pub fn display_name(name : String) -> String {
  guard name.find_by(ch => ch < ' ') is Some(start) else { return name }
  let out = StringBuilder()
  out.write_view(name[:start])
  for ch in name[start:] {
    if ch < ' ' {
      out.write_char('^')
      out.write_char((ch.to_int() + 64).unsafe_to_char())
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}
