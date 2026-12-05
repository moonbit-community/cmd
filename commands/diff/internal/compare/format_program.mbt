///|
priv enum FormatValue {
  Number(Int64)
  Field(Byte)
}

///|
priv enum Padding {
  Before
  After
  Zeros
}

///|
priv enum LineSource {
  Deleted
  Inserted
  Shared
}

///|
priv struct NumberFormat {
  conversion : Byte
  width : Int32
  precision : Int32?
  padding : Padding
}

///|
priv enum FormatOp {
  Literal(BytesView)
  Character(Byte)
  Record(newline~ : Bool)
  Lines(LineSource)
  Integer(Byte, NumberFormat)
  IfDifferent(FormatValue, FormatValue, Int32)
  Jump(Int32)
}

///|
priv enum OpenBranch {
  Then(Int32, FormatValue, FormatValue)
  Else(Int32)
}

///|
fn group_field(byte : Byte) -> Bool {
  byte is (b'e' | b'f' | b'l' | b'm' | b'n' | b'E' | b'F' | b'L' | b'M' | b'N')
}

///|
fn format_decimal(source : Bytes, start : Int32) -> (Int64?, Int32) {
  let mut i = start
  let mut n : Int64? = Some(0)
  while i < source.length() && source[i] is (b'0'..<=b'9') {
    let digit = (source[i].to_int() - 48).to_int64()
    if n is Some(value) {
      n = if value > (@int64.MAX_VALUE - digit) / 10 {
        None
      } else {
        Some(value * 10 + digit)
      }
    }
    i += 1
  }
  (n, i)
}

///|
fn format_value(source : Bytes, start : Int32) -> (FormatValue, Int32)? {
  guard start < source.length() else { return None }
  if group_field(source[start]) {
    return Some((Field(source[start]), start + 1))
  }
  let (n, end) = format_decimal(source, start)
  if n is Some(n) && end > start {
    Some((Number(n), end))
  } else {
    None
  }
}

///|
fn char_literal(source : Bytes, start : Int32) -> (Byte, Int32)? {
  guard start < source.length() - 2 && source[start] == b'\'' else {
    return None
  }
  let byte = source[start + 1]
  if byte != b'\\' {
    return if byte != b'\'' && source[start + 2] == b'\'' {
      Some((byte, start + 3))
    } else {
      None
    }
  }
  let mut i = start + 2
  let mut n = 0
  while i < source.length() && i - start < 5 && source[i] is (b'0'..<=b'7') {
    n = n * 8 + source[i].to_int() - 48
    i += 1
  }
  if i > start + 2 && i < source.length() && source[i] == b'\'' {
    Some((n.to_byte(), i + 1))
  } else {
    None
  }
}

///|
// A valid numeric directive with a width or precision beyond printf's int
// range consumes the directive and produces no bytes.
fn printf_op(
  source : Bytes,
  start : Int32,
  group : Bool,
) -> (FormatOp?, Int32)? {
  let mut i = start
  let mut left = false
  let mut zero = false
  while i < source.length() && source[i] is (b'-' | b'\'' | b'0') {
    left = left || source[i] == b'-'
    zero = zero || source[i] == b'0'
    i += 1
  }
  let (width, end) = format_decimal(source, i)
  i = end
  let mut precision : Int64? = None
  let mut overflow = false
  if i < source.length() && source[i] == b'.' {
    let (p, end) = format_decimal(source, i + 1)
    precision = p
    overflow = p is None || (p is Some(n) && n > 2147483647L)
    i = end
  }
  guard i < source.length() - 1 else { return None }
  let conversion = source[i]
  if conversion == b'c' {
    return char_literal(source, i + 1).map(x => (Some(Character(x.0)), x.1))
  }
  let field = source[i + 1]
  guard conversion is (b'd' | b'o' | b'x' | b'X') &&
    (if group { group_field(field) } else { field == b'n' }) else {
    return None
  }
  guard width is Some(w) && w <= 2147483647L && !overflow else {
    return Some((None, i + 2))
  }
  let form : NumberFormat = {
    conversion,
    width: w.to_int(),
    precision: precision.map(Int64::to_int),
    padding: if left {
      After
    } else if zero && precision is None {
      Zeros
    } else {
      Before
    },
  }
  Some((Some(Integer(field, form)), i + 2))
}

///|
fn format_program(text : String, group~ : Bool) -> Array[FormatOp] {
  let source = @utf8.encode(text)
  let parts : Array[FormatOp] = []
  let branches : Array[OpenBranch] = []
  let mut literal = 0
  let mut i = 0
  fn flush() -> Unit {
    if literal < i {
      parts.push(Literal(source[literal:i]))
    }
  }
  while i < source.length() {
    let byte = source[i]
    if byte == b':' && branches.last() is Some(Then(at, a, b)) {
      flush()
      parts[at] = IfDifferent(a, b, parts.length() + 1)
      branches[branches.length() - 1] = Else(parts.length())
      parts.push(Jump(0))
      i += 1
      literal = i
      continue
    }
    if byte == b')' && branches.last() is Some(Else(at)) {
      flush()
      parts[at] = Jump(parts.length())
      ignore(branches.pop())
      i += 1
      literal = i
      continue
    }
    guard byte == b'%' && i < source.length() - 1 else {
      i += 1
      continue
    }
    let spec = source[i + 1]
    let (op, end) : (FormatOp?, Int32) = match spec {
      b'%' => (Some(Character(b'%')), i + 2)
      b'l' | b'L' if !group => (Some(Record(newline=spec == b'L')), i + 2)
      b'<' if group => (Some(Lines(Deleted)), i + 2)
      b'>' if group => (Some(Lines(Inserted)), i + 2)
      b'=' if group => (Some(Lines(Shared)), i + 2)
      b'(' if group => {
        guard format_value(source, i + 2) is Some((a, eq)) &&
          eq < source.length() &&
          source[eq] == b'=' &&
          format_value(source, eq + 1) is Some((b, q)) &&
          q < source.length() &&
          source[q] == b'?' else {
          i += 1
          continue
        }
        flush()
        branches.push(Then(parts.length(), a, b))
        parts.push(IfDifferent(a, b, 0))
        i = q + 1
        literal = i
        continue
      }
      _ => {
        guard printf_op(source, i + 1, group) is Some(result) else {
          i += 1
          continue
        }
        result
      }
    }
    flush()
    if op is Some(item) {
      parts.push(item)
    }
    i = end
    literal = i
  }
  flush()
  for branch in branches {
    match branch {
      Then(at, a, b) => parts[at] = IfDifferent(a, b, parts.length())
      Else(at) => parts[at] = Jump(parts.length())
    }
  }
  parts
}
