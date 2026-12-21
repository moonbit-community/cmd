///|
pub(all) enum UnicodeDisplay {
  Escape(highlight~ : Bool)
  Hex
  Locale
  Invalid
}

///|
fn write_hex_byte(output : @buffer.Buffer, value : Int32) -> Unit {
  let digits = b"0123456789abcdef"
  // Each binutils escape component has a minimum width of two hex digits.
  if value >= 256 {
    output.write_byte(digits[value >> 8])
  }
  output.write_byte(digits[(value >> 4) & 15])
  output.write_byte(digits[value & 15])
}

///|
fn UnicodeDisplay::render(
  self : UnicodeDisplay,
  output : @buffer.Buffer,
  bytes : BytesView,
) -> Bool {
  match self {
    Locale => output.write_byte(bytes[0])
    Hex => {
      output.write_bytesview(b"<0x")
      for byte in bytes {
        write_hex_byte(output, byte.to_int())
      }
      output.write_byte(b'>')
    }
    Escape(highlight~) => {
      if highlight {
        output.write_bytesview(b"\x1b[31;47m")
      }
      output.write_bytesview(b"\\u")
      let first = bytes[0].to_int()
      let second = bytes[1].to_int() & 63
      match bytes.length() {
        2 => {
          write_hex_byte(output, (first & 28) >> 2)
          write_hex_byte(output, ((first & 3) << 6) | second)
        }
        3 => {
          write_hex_byte(output, ((first & 15) << 4) | (second >> 2))
          write_hex_byte(output, ((second & 3) << 6) | (bytes[2].to_int() & 63))
        }
        _ => {
          let third = bytes[2].to_int() & 63
          // Binutils 2.44 prints these three components separately.
          write_hex_byte(output, ((first & 7) << 6) | (second >> 2))
          write_hex_byte(output, ((second & 3) << 6) | (third >> 2))
          write_hex_byte(output, ((third & 3) << 6) | (bytes[3].to_int() & 63))
        }
      }
      if highlight {
        output.write_bytesview(b"\x1b[0m")
      }
    }
    Invalid => return false
  }
  true
}

///|
#warnings("-cancellable_defer")
async fn write_unicode(
  read_chunk : async () -> Bytes?,
  runs : Runs,
  display : UnicodeDisplay,
  whitespace : Bool,
  section_start : Int64?,
) -> Unit {
  let mut offset = 0L
  let mut carry = b""
  let mut file_base = 0L
  let mut address_base = 0L
  for ;; {
    let chunk = {
      errdefer runs.finish()
      read_chunk()
    }
    guard chunk is Some(chunk) else { break }
    let data = if carry.is_empty() { chunk } else { carry + chunk }
    let output = @buffer.Buffer()
    let mut characters = 0
    let mut start = 0
    async fn flush_run() -> Unit {
      if characters > 0 {
        // GNU uses an unsigned 32-bit read count relative to the last
        // emitted run. A replayed byte can precede this base by one.
        let address = match section_start {
          Some(base) => base + offset + start.to_int64()
          None =>
            address_base +
            ((offset + start.to_int64() - file_base) & 0xffffffffL)
        }
        runs.append(output.to_bytes(), characters, address)
        output.reset()
        characters = 0
      }
    }
    let mut i = 0
    while i < data.length() {
      if characters == 0 {
        start = i
      }
      let first = data[i]
      if printable(first, false, whitespace) {
        let begin = i
        i += 1
        while i < data.length() && printable(data[i], false, whitespace) {
          i += 1
        }
        output.write_bytesview(data[begin:i])
        characters += i - begin
        continue
      }
      let mut next = i + 1
      let mut consumed = next
      if first >= 0xc0 {
        let width = if first < 0xe0 { 2 } else if first < 0xf0 { 3 } else { 4 }
        while next < data.length() &&
              next - i < width &&
              (data[next] & 0xc0) == 0x80 {
          next += 1
        }
        if next - i == width {
          if display.render(output, data[i:next]) {
            characters += 1
            i = next
            continue
          }
          consumed = next
        } else if next == data.length() {
          break
        } else {
          // The noncontinuation was read and will begin the next scan.
          consumed = next + 1
        }
      }
      flush_run()
      if runs.state is Emitting {
        let position = offset + consumed.to_int64()
        address_base += (position - file_base) & 0xffffffffL
        file_base = position
      }
      runs.finish()
      i = next
    }
    flush_run()
    carry = data[i:].to_owned()
    offset += i.to_int64()
  }
  runs.finish()
}
