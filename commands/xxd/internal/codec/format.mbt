///|
fn hex_digit(value : Int32, upper~ : Bool = false) -> Byte {
  (if value < 10 {
    0x30 + value
  } else {
    (if upper { 0x41 } else { 0x61 }) + value - 10
  }).to_byte()
}

///|
pub fn write_hex_byte(
  output : @buffer.Buffer,
  byte : Byte,
  upper~ : Bool = false,
) -> Unit {
  output.write_byte(hex_digit(byte.to_int() >> 4, upper~))
  output.write_byte(hex_digit(byte.to_int() & 15, upper~))
}

///|
fn display_byte(byte : Byte, ebcdic : Bool) -> Byte {
  let code = byte.to_int()
  let code = if !ebcdic {
    code
  } else {
    match code {
      129..<=137 => code - 129 + 0x61
      145..<=153 => code - 145 + 0x6a
      162..<=169 => code - 162 + 0x73
      193..<=201 => code - 193 + 0x41
      209..<=217 => code - 209 + 0x4a
      226..<=233 => code - 226 + 0x53
      240..<=249 => code - 240 + 0x30
      64 => 32
      75 => 46
      76 => 60
      77 => 40
      78 => 43
      79 => 124
      80 => 38
      90 => 33
      91 => 36
      92 => 42
      93 => 41
      94 => 59
      95 => 126
      96 => 45
      97 => 47
      107 => 44
      108 => 37
      109 => 95
      110 => 62
      111 => 63
      121 => 96
      122 => 58
      123 => 35
      124 => 64
      125 => 39
      126 => 61
      127 => 34
      154 => 94
      173 => 91
      189 => 93
      192 => 123
      208 => 125
      224 => 92
      _ => 46
    }
  }
  if code >= 32 && code < 127 {
    code.to_byte()
  } else {
    b'.'
  }
}

///|
fn byte_color(byte : Byte, rendered : Byte, ebcdic : Bool) -> Bytes {
  if rendered != b'.' || byte == (if ebcdic { b'\x4b' } else { b'.' }) {
    return b"\x1b[1;32m"
  }
  match byte {
    b'\x00' => b"\x1b[1;37m"
    b'\xff' => b"\x1b[1;34m"
    b'\r' => b"\x1b[1;33m"
    b'\x05' | b'\x25' if ebcdic => b"\x1b[1;33m"
    b'\t' | b'\n' if !ebcdic => b"\x1b[1;33m"
    _ => b"\x1b[1;31m"
  }
}

///|
fn decorate(
  line : FixedArray[Byte],
  start : Int32,
  prefix : Bytes,
  width : Int32,
) -> Int32 {
  for i, byte in prefix {
    line[start + i] = byte
  }
  let text = start + prefix.length()
  for i, byte in b"\x1b[0m" {
    line[text + width + i] = byte
  }
  text
}

///|
fn blank_fields(line : FixedArray[Byte], start : Int32, count : Int32) -> Unit {
  let blank = b"\x1b[1;31m \x1b[0m"
  for i in 0..<count {
    for j, byte in blank {
      line[start + i * blank.length() + j] = byte
    }
  }
}

///|
pub fn dump_line(
  data : BytesView,
  opts : Spec,
  offset : Int64,
  decimal~ : Bool = false,
  color~ : Bool = false,
) -> Bytes {
  // Display offsets wrap like the provider's unsigned long; input positions stay checked.
  let address = (offset.reinterpret_as_uint64() + opts.display_offset).to_string(
    radix=if decimal { 10 } else { 16 },
  )
  let prefix_length = address.length().max(8) + 1
  let digits = if opts.style is Bits { 8 } else if color { 13 } else { 2 }
  let group_width = digits * opts.group + 1
  let groups = (opts.cols + opts.group - 1) / opts.group
  let field_start = prefix_length + 1
  let width = if opts.style is Little && !color {
    group_width * groups
  } else {
    (group_width * opts.cols - 1) / opts.group +
    (if opts.style is Little { 1 } else { 0 })
  }
  let display = prefix_length + 3 + width
  let stride = if color { 12 } else { 1 }
  let end = display + data.length() * stride
  let capacity = (field_start + group_width * groups).max(end + 1)
  let line : FixedArray[Byte] = FixedArray::make(capacity, b' ')
  let padding = prefix_length - 1 - address.length()
  for i in 0..<padding {
    line[i] = b'0'
  }
  for i in 0..<address.length() {
    line[padding + i] = address[i].to_int().to_byte()
  }
  line[prefix_length - 1] = b':'
  for position, byte in data {
    let index = if opts.style is Little {
      position ^ (opts.group - 1)
    } else {
      position
    }
    let at = field_start + group_width * index / opts.group
    let rendered = display_byte(byte, opts.ebcdic)
    let ansi = if color { byte_color(byte, rendered, opts.ebcdic) } else { b"" }
    if opts.style is Bits {
      for bit in 0..<8 {
        line[at + bit] = if (byte.to_int() & (1 << (7 - bit))) != 0 {
          b'1'
        } else {
          b'0'
        }
      }
    } else {
      let at = if color { decorate(line, at, ansi, 2) } else { at }
      line[at] = hex_digit(byte.to_int() >> 4, upper=opts.upper)
      line[at + 1] = hex_digit(byte.to_int() & 15, upper=opts.upper)
    }
    let at = display + position * stride
    let at = if color { decorate(line, at, ansi, 1) } else { at }
    line[at] = rendered
  }
  if color && !(opts.style is Bits) && data.length() < opts.cols {
    let mut used = data.length()
    if opts.style is Little && used % opts.group != 0 {
      let group_start = used - used % opts.group
      let fill = opts.group - used % opts.group
      blank_fields(
        line,
        field_start + group_width * group_start / opts.group,
        fill,
      )
      used += fill
    }
    let remaining = opts.cols - used
    if remaining > 0 {
      let start = field_start +
        group_width * used / opts.group +
        remaining +
        remaining / opts.group
      blank_fields(line, start, remaining)
    }
  }
  line[end] = b'\n'
  if end + 1 == capacity {
    line.unsafe_reinterpret_as_bytes()
  } else {
    Bytes::from_array(line[:end + 1])
  }
}
