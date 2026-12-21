///|
fn field_ranges(line : Bytes, separator : Byte?) -> Array[(Int32, Int32)] {
  let ranges : Array[(Int32, Int32)] = []
  match separator {
    Some(delimiter) => {
      let mut start = 0
      for index, byte in line {
        if byte == delimiter {
          ranges.push((start, index))
          start = index + 1
        }
      }
      ranges.push((start, line.length()))
    }
    None => {
      let mut start = 0
      let mut index = 0
      let mut seen_nonblank = false
      while index < line.length() {
        if byte_is_blank(line[index]) {
          if seen_nonblank {
            ranges.push((start, index))
            start = index
            seen_nonblank = false
          }
        } else {
          seen_nonblank = true
        }
        index += 1
      }
      if start < line.length() {
        ranges.push((start, line.length()))
      }
    }
  }
  ranges
}

///|
fn key_offset(
  line : Bytes,
  position : Position,
  ranges : Array[(Int32, Int32)],
  end~ : Bool,
) -> Int32 {
  guard ranges.get(position.field - 1) is Some((first, limit)) else {
    return line.length()
  }
  if end && position.character == 0 {
    return limit
  }
  let mut start = first
  if position.skip_blanks {
    while start < line.length() && byte_is_blank(line[start]) {
      start += 1
    }
  }
  // Explicit offsets count from the field into the rest of the record.
  let offset = if end { position.character } else { position.character - 1 }
  start + offset.min(line.length() - start)
}

///|
fn extract_key(
  line : Bytes,
  spec : KeySpec,
  ranges : Array[(Int32, Int32)],
) -> BytesView {
  let start = key_offset(line, spec.start, ranges, end=false)
  let end = match spec.end {
    Some(position) => key_offset(line, position, ranges, end=true)
    None => line.length()
  }
  line[start:end.max(start)]
}

///|
pub fn transforms_key(modifiers : Modifiers) -> Bool {
  modifiers.ignore_leading_blanks ||
  modifiers.ignore_nonprinting ||
  modifiers.dictionary_order ||
  modifiers.fold_case
}

///|
fn transformed_key(key : BytesView, modifiers : Modifiers) -> Bytes {
  if !transforms_key(modifiers) {
    return key.to_owned()
  }
  let output : Array[Byte] = []
  let mut start = 0
  if modifiers.ignore_leading_blanks {
    while start < key.length() && byte_is_blank(key[start]) {
      start += 1
    }
  }
  for byte in key[start:] {
    if modifiers.ignore_nonprinting &&
      (byte.to_int() < 0x20 || byte.to_int() > 0x7E) {
      continue
    }
    if modifiers.dictionary_order &&
      !byte_is_blank(byte) &&
      !byte_is_alphanumeric(byte) {
      continue
    }
    let value = byte.to_int()
    output.push(
      if modifiers.fold_case && value >= 0x61 && value <= 0x7A {
        (value - 0x20).to_byte()
      } else {
        byte
      },
    )
  }
  Bytes::from_array(output)
}

///|
pub fn annotate(
  line : Bytes,
  specs : Array[KeySpec],
  global : Modifiers,
  separator : Byte?,
  fallback : Bool,
) -> Bytes {
  let out = @buffer.Buffer()
  for byte in line {
    out.write_byte(if byte == b'\t' { b'>' } else { byte })
  }
  fn underline(offset : Int32, bytes : BytesView, modifiers : Modifiers) {
    let mut start = 0
    let numeric = modifiers.mode is (Numeric | GeneralNumeric | HumanNumeric)
    if modifiers.ignore_leading_blanks || numeric {
      while start < bytes.length() && byte_is_blank(bytes[start]) {
        start += 1
      }
    }
    let mut size = bytes.length() - start
    if numeric {
      let general = modifiers.mode == GeneralNumeric
      size = numeric_slice(bytes[start:].to_owned(), general, general).map_or(
        0,
        n => n.length(),
      )
      if modifiers.mode == HumanNumeric &&
        size > 0 &&
        size + start < bytes.length() &&
        b"kKMGTPEZYRQ".iter().any(ch => ch == bytes[size + start]) {
        size += 1
      }
    }
    out.write_byte(b'\n')
    out.write_string_utf8(" ".repeat(offset + start))
    out.write_string_utf8(
      if size == 0 {
        "^ no match for key"
      } else {
        "_".repeat(size)
      },
    )
  }
  if specs.is_empty() {
    underline(0, line[:], global)
  } else {
    let ranges = field_ranges(line, separator)
    for spec in specs {
      underline(
        key_offset(line, spec.start, ranges, end=false),
        extract_key(line, spec, ranges),
        spec.modifiers,
      )
    }
  }
  if fallback &&
    (
      !specs.is_empty() ||
      global.mode is (Numeric | GeneralNumeric | HumanNumeric | Month) ||
      global.ignore_leading_blanks
    ) {
    out.write_byte(b'\n')
    out.write_string_utf8(
      if line.is_empty() {
        "^ no match for key"
      } else {
        "_".repeat(line.length())
      },
    )
  }
  out.to_bytes()
}
