///|
pub suberror FormatError {
  FormatError(String)
}

///|
pub struct Format {
  priv kind : Char
  size : Int32
  priv trailer : Bool
  priv floating : FloatKind?
}

///|
pub fn parse_formats(text : String) -> Array[Format] raise FormatError {
  let result : Array[Format] = []
  let mut i = 0
  while i < text.length() {
    let kind = text[i].to_int().unsafe_to_char()
    if kind != 'a' &&
      kind != 'c' &&
      kind != 'd' &&
      kind != 'u' &&
      kind != 'o' &&
      kind != 'x' &&
      kind != 'f' {
      raise FormatError(
        "unsupported format '\{kind}'; use a, c, integer d/u/o/x, or f formats",
      )
    }
    i += 1
    let mut floating : FloatKind? = None
    let mut size = if kind == 'a' || kind == 'c' { 1 } else { 4 }
    if kind == 'f' {
      size = 8
      floating = Some(Double)
      if i < text.length() {
        match text[i] {
          'B' => {
            floating = Some(BFloat)
            size = 2
            i += 1
          }
          'H' => {
            floating = Some(Half)
            size = 2
            i += 1
          }
          'F' => {
            floating = Some(Single)
            size = 4
            i += 1
          }
          'D' => i += 1
          'L' => {
            floating = Some(Extended80)
            size = 16
            i += 1
          }
          '0'..<='9' => {
            let start = i
            while i < text.length() && text[i] is ('0'..<='9') {
              i += 1
            }
            size = @string.parse_int(text[start:i]) catch {
              _ => raise FormatError("invalid type string '\{text}'")
            }
            floating = Some(
              match size {
                2 => Half
                4 => Single
                8 => Double
                16 => Extended80
                _ =>
                  raise FormatError(
                    "invalid type string '\{text}';\nthis system doesn't provide a \{size}-byte floating point type",
                  )
              },
            )
          }
          _ => ()
        }
      }
    } else if kind != 'a' && kind != 'c' && i < text.length() {
      match text[i] {
        '1' | 'C' => {
          size = 1
          i += 1
        }
        '2' | 'S' => {
          size = 2
          i += 1
        }
        '4' | 'I' => {
          size = 4
          i += 1
        }
        '8' | 'L' => {
          size = 8
          i += 1
        }
        _ => ()
      }
    }
    let trailer = i < text.length() && text[i] == 'z'
    if trailer {
      i += 1
    }
    result.push({ kind, size, trailer, floating, })
  }
  if result.is_empty() {
    raise FormatError("empty output format")
  }
  result
}

///|
fn Format::width(self : Format) -> Int32 {
  if self.floating is Some(kind) {
    return kind.width()
  }
  match self.kind {
    'a' | 'c' => 3
    'x' => self.size * 2
    'o' => (self.size * 8 + 2) / 3
    'u' =>
      match self.size {
        1 => 3
        2 => 5
        4 => 10
        _ => 20
      }
    _ =>
      match self.size {
        1 => 4
        2 => 6
        4 => 11
        _ => 20
      }
  }
}

///|
fn character(byte : Byte, named : Bool) -> String {
  let names = [
    "nul", "soh", "stx", "etx", "eot", "enq", "ack", "bel", "bs", "ht", "nl", "vt",
    "ff", "cr", "so", "si", "dle", "dc1", "dc2", "dc3", "dc4", "nak", "syn", "etb",
    "can", "em", "sub", "esc", "fs", "gs", "rs", "us", "sp",
  ]
  let code = if named { byte.to_int() & 127 } else { byte.to_int() }
  let text = if named && code <= 32 {
    names[code]
  } else if named && code == 127 {
    "del"
  } else if code >= 32 && code <= 126 {
    code.unsafe_to_char().to_string()
  } else {
    match code {
      0 => "\\0"
      7 => "\\a"
      8 => "\\b"
      9 => "\\t"
      10 => "\\n"
      11 => "\\v"
      12 => "\\f"
      13 => "\\r"
      _ => code.to_string(radix=8).pad_start(3, '0')
    }
  }
  text.pad_start(3, ' ')
}

///|
fn value_at(
  data : BytesView,
  start : Int32,
  size : Int32,
  big : Bool,
) -> UInt64 {
  let mut result = 0UL
  for i in 0..<size {
    let byte = if start + i < data.length() {
      data[start + i].to_uint64()
    } else {
      0UL
    }
    let shift = if big { (size - i - 1) * 8 } else { i * 8 }
    result = result | (byte << shift)
  }
  result
}

///|
fn Format::field(
  self : Format,
  data : BytesView,
  start : Int32,
  big : Bool,
) -> String {
  if self.floating is Some(kind) {
    let text = @numfmt.format_roundtrip(
      float_at(data, start, self.size, big, kind),
      kind.profile(),
    )
    return text.pad_start(self.width(), ' ')
  }
  if self.kind == 'a' || self.kind == 'c' {
    return character(data[start], self.kind == 'a')
  }
  let value = value_at(data, start, self.size, big)
  let width = self.width()
  match self.kind {
    'x' => value.to_string(radix=16).pad_start(width, '0')
    'o' => value.to_string(radix=8).pad_start(width, '0')
    'u' => value.to_string().pad_start(width, ' ')
    _ => {
      let signed = if self.size == 8 {
        value.reinterpret_as_int64()
      } else {
        let bits = self.size * 8
        if (value & (1UL << (bits - 1))) != 0UL {
          value.reinterpret_as_int64() - (1L << bits)
        } else {
          value.reinterpret_as_int64()
        }
      }
      signed.to_string().pad_start(width, ' ')
    }
  }
}

///|
fn address(offset : Int64, base : Int32) -> String {
  if base == 0 {
    ""
  } else {
    offset
    .reinterpret_as_uint64()
    .to_string(radix=base)
    .pad_start(if base == 16 { 6 } else { 7 }, '0')
  }
}

///|
pub fn render_row(
  data : BytesView,
  offset : Int64,
  width : Int32,
  formats : Array[Format],
  base : Int32,
  big : Bool,
  label~ : Int64? = None,
) -> String {
  let mut line_width = 0
  for format in formats {
    line_width = line_width.max((format.width() + 1) * (width / format.size))
  }
  let out = StringBuilder()
  for index, format in formats {
    out.write_string(
      if index == 0 {
        labeled_address(offset, base, label)
      } else {
        " ".repeat(
          if base == 0 && label is Some(_) {
            7
          } else {
            address(offset, base).length()
          },
        )
      },
    )
    let fields = width / format.size
    let field_width = format.width()
    let padding = line_width - fields * field_width
    let count = (data.length() + format.size - 1) / format.size
    for field in 0..<count {
      let remaining = fields - field
      let pad = (remaining.to_int64() * padding.to_int64() / fields.to_int64() -
      (remaining - 1).to_int64() * padding.to_int64() / fields.to_int64()).to_int()
      for _ in 0..<pad {
        out.write_char(' ')
      }
      out.write_string(format.field(data, field * format.size, big))
    }
    if format.trailer {
      let missing = fields - count
      let spaces = missing * field_width +
        (missing.to_int64() * padding.to_int64() / fields.to_int64()).to_int()
      for _ in 0..<spaces {
        out.write_char(' ')
      }
      out.write_string("  >")
      for byte in data {
        out.write_char(
          if byte >= b' ' && byte <= b'~' {
            byte.to_int().unsafe_to_char()
          } else {
            '.'
          },
        )
      }
      out.write_char('<')
    }
    out.write_char('\n')
  }
  out.to_string()
}
