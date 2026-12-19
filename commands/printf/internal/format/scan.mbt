///|
priv struct Context {
  out : Array[Byte]
  args : ArrayView[String]
  mut arg_index : Int32
  messages : Array[String]
  mut exit_error : Bool
}

///|
fn Context::next_arg(self : Context) -> String? {
  if self.arg_index < self.args.length() {
    let value = self.args[self.arg_index]
    self.arg_index += 1
    Some(value)
  } else {
    None
  }
}

///|
/// Record a diagnostic that also makes the final exit status 1.
fn Context::warn(self : Context, msg : String) -> Unit {
  self.messages.push(msg)
  self.exit_error = true
}

///|
/// Record a diagnostic that leaves the exit status unchanged.
fn Context::notice(self : Context, msg : String) -> Unit {
  self.messages.push(msg)
}

///|
fn is_blank(c : Char) -> Bool {
  c.to_int() is (0x20 | 0x09 | 0x0A | 0x0D | 0x0B | 0x0C)
}

///|
const UINT64_MAX : UInt64 = 0xFFFF_FFFF_FFFF_FFFF

///|
const INT64_MAX_MAG : UInt64 = 0x7FFF_FFFF_FFFF_FFFF

///|
const INT64_MIN_MAG : UInt64 = 0x8000_0000_0000_0000

///|
let float_profile : @numfmt.Profile = @numfmt.Extended80

///|
/// Parse a printf integer argument like strtoimax/strtoumax: leading blanks,
/// 'C or "C for a character code, then the longest valid decimal, 0x hex, or
/// leading-0 octal prefix. Trailing text warns; overflow clamps and warns.
/// Returns the value's 64-bit pattern.
fn parse_integer(ctx : Context, text : String, unsigned~ : Bool) -> Int64 {
  let chars : Array[Char] = text.iter().collect()
  let mut i = 0
  while i < chars.length() && is_blank(chars[i]) {
    i += 1
  }
  if i >= chars.length() {
    ctx.warn("printf: '\{text}': expected a numeric value")
    return 0
  }
  if chars[i] == '\'' || chars[i] == '"' {
    if i + 1 >= chars.length() {
      ctx.warn("printf: '\{text}': expected a numeric value")
      return 0
    }
    if i + 2 < chars.length() {
      let sb = StringBuilder()
      for k in (i + 2)..<chars.length() {
        sb.write_char(chars[k])
      }
      ctx.notice(
        "printf: warning: \{sb}: character(s) following character constant have been ignored",
      )
    }
    return chars[i + 1].to_int().to_int64()
  }
  let mut neg = false
  if chars[i] == '+' || chars[i] == '-' {
    neg = chars[i] == '-'
    i += 1
  }
  let mut base = 10
  let mut digits_start = i
  if i < chars.length() &&
    chars[i] == '0' &&
    i + 1 < chars.length() &&
    (chars[i + 1] == 'x' || chars[i + 1] == 'X') &&
    i + 2 < chars.length() &&
    hex_val(chars[i + 2]) >= 0 {
    base = 16
    digits_start = i + 2
  } else if i < chars.length() && chars[i] == '0' {
    base = 8
  }
  let mut j = digits_start
  let mut any = false
  let mut mag : UInt64 = 0
  let mut overflow = false
  while j < chars.length() {
    let d = match base {
      16 => hex_val(chars[j])
      8 => if chars[j] is ('0'..<='7') { chars[j].to_int() - 0x30 } else { -1 }
      _ => if chars[j] is ('0'..<='9') { chars[j].to_int() - 0x30 } else { -1 }
    }
    if d < 0 {
      break
    }
    any = true
    let big_base = base.to_int64().reinterpret_as_uint64()
    let big_d = d.to_int64().reinterpret_as_uint64()
    if mag > (UINT64_MAX - big_d) / big_base {
      overflow = true
    } else {
      mag = mag * big_base + big_d
    }
    j += 1
  }
  if !any {
    ctx.warn("printf: '\{text}': expected a numeric value")
    return 0
  }
  // A range error supersedes the partial-conversion warning, like GNU.
  let range_error = if unsigned {
    overflow
  } else if neg {
    overflow || mag > INT64_MIN_MAG
  } else {
    overflow || mag > INT64_MAX_MAG
  }
  if range_error {
    ctx.warn("printf: '\{text}': Numerical result out of range")
    return if unsigned {
      UINT64_MAX.reinterpret_as_int64()
    } else if neg {
      INT64_MIN_MAG.reinterpret_as_int64()
    } else {
      INT64_MAX_MAG.reinterpret_as_int64()
    }
  }
  if j < chars.length() {
    ctx.warn("printf: '\{text}': value not completely converted")
  }
  let bits = mag.reinterpret_as_int64()
  if neg {
    -bits
  } else {
    bits
  }
}

///|
fn parse_float_arg(ctx : Context, text : String) -> @numfmt.Value {
  let chars : Array[Char] = text.iter().collect()
  let mut index = 0
  while index < chars.length() && is_blank(chars[index]) {
    index += 1
  }
  if index < chars.length() && chars[index] is ('\'' | '"') {
    if index + 1 >= chars.length() {
      ctx.warn("printf: '\{text}': expected a numeric value")
      return @numfmt.zero()
    }
    if index + 2 < chars.length() {
      let suffix = StringBuilder()
      for next in (index + 2)..<chars.length() {
        suffix.write_char(chars[next])
      }
      ctx.notice(
        "printf: warning: \{suffix}: character(s) following character constant have been ignored",
      )
    }
    return @numfmt.parse_prefix(
        chars[index + 1].to_int().to_string(),
        float_profile,
      ).0
  }
  let (number, consumed, range_error) = @numfmt.parse_prefix(
    text, float_profile,
  )
  if consumed == 0 {
    ctx.warn("printf: '\{text}': expected a numeric value")
  } else if range_error {
    ctx.warn("printf: '\{text}': Numerical result out of range")
  } else if consumed < chars.length() {
    ctx.warn("printf: '\{text}': value not completely converted")
  }
  number
}

///|
fn emit_signed(
  ctx : Context,
  n : Int64,
  width : Int32?,
  prec : Int32?,
  minus : Bool,
  plus : Bool,
  space : Bool,
  zero : Bool,
) -> Unit {
  let negf = n < 0
  let mag = if negf {
    (-n).reinterpret_as_uint64()
  } else {
    n.reinterpret_as_uint64()
  }
  let body = apply_precision(mag.to_string(), prec)
  let sign = if negf {
    "-"
  } else if plus {
    "+"
  } else if space {
    " "
  } else {
    ""
  }
  let zero_eff = zero && !minus && prec is None
  push_string_utf8(ctx.out, pad_field(sign, body, width, minus, zero_eff))
}

///|
fn emit_unsigned(
  ctx : Context,
  u : UInt64,
  radix : Int32,
  upper : Bool,
  alt : Bool,
  width : Int32?,
  prec : Int32?,
  minus : Bool,
  zero : Bool,
) -> Unit {
  let digits = u.to_string(radix~)
  let mut body = apply_precision(
    if upper {
      digits.to_upper()
    } else {
      digits
    },
    prec,
  )
  let mut prefix = ""
  if alt && radix == 8 && !body.has_prefix("0") {
    body = "0" + body
  }
  if alt && radix == 16 && u != 0 {
    prefix = if upper { "0X" } else { "0x" }
  }
  let zero_eff = zero && !minus && prec is None
  push_string_utf8(ctx.out, pad_field(prefix, body, width, minus, zero_eff))
}

///|
fn emit_float(
  ctx : Context,
  conv : Char,
  x : @numfmt.Value,
  width : Int32?,
  prec : Int32?,
  minus : Bool,
  plus : Bool,
  space : Bool,
  zero : Bool,
  alt : Bool,
) -> Unit {
  let body = @numfmt.format_magnitude(
    x,
    conv,
    prec,
    alt,
    float_profile,
    normalized_hex=false,
  )
  let nonfinite = match x {
    @numfmt.Finite(_, _, _) => false
    _ => true
  }
  let sign = if x.is_negative() {
    "-"
  } else if plus {
    "+"
  } else if space {
    " "
  } else {
    ""
  }
  let (prefix, body) = if conv is ('a' | 'A') && !nonfinite {
    (sign + body[:2].to_owned(), body[2:].to_owned())
  } else {
    (sign, body)
  }
  push_string_utf8(
    ctx.out,
    pad_field(prefix, body, width, minus, zero && !minus && !nonfinite),
  )
}

///|
fn emit_b(ctx : Context, text : String) -> Unit raise FormatEnd {
  let chars = text.iter().collect()
  for i = 0; i < chars.length(); {
    if chars[i] == '\\' {
      continue i + emit_escape(ctx.out, chars, i, in_b=true)
    }
    push_char_utf8(ctx.out, chars[i])
    continue i + 1
  }
}

///|
/// GNU printf's per-conversion modifier rules, derived empirically:
/// %b and %% take no modifiers; # is limited to o/x/X and floats; the zero
/// flag is invalid for s/c; %c takes no precision.
fn spec_valid(
  conv : Char,
  minus : Bool,
  plus : Bool,
  space : Bool,
  zero : Bool,
  alt : Bool,
  width : Int32?,
  prec : Int32?,
) -> Bool {
  match conv {
    'd' | 'i' | 'u' => !alt
    'o' | 'x' | 'X' | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' | 'a' | 'A' => true
    's' => !zero && !alt
    'c' => !zero && !alt && prec is None
    'b' | 'q' | '%' =>
      !minus &&
      !plus &&
      !space &&
      !zero &&
      !alt &&
      width is None &&
      prec is None
    _ => true
  }
}

///|
/// Field widths allocate real padding, so cap them far below INT_MAX.
const MAX_WIDTH : Int32 = 100000000

///|
fn field_digits(
  chars : Array[Char],
  start : Int32,
  name : String,
) -> (Int32, Int32) raise FormatEnd {
  for i = start, n = 0; i < chars.length() && chars[i] is ('0'..<='9'); {
    let digit = chars[i].to_int() - 0x30
    if n > (MAX_WIDTH - digit) / 10 {
      let text = StringBuilder()
      for k = start; k < chars.length() && chars[k] is ('0'..<='9'); k = k + 1 {
        text.write_char(chars[k])
      }
      raise Invalid("printf: invalid \{name}: '\{text}'")
    }
    continue i + 1, n * 10 + digit
  } nobreak {
    (n, i)
  }
}

///|
fn Context::integer(self : Context, unsigned~ : Bool = false) -> Int64 {
  match self.next_arg() {
    Some(arg) => parse_integer(self, arg, unsigned~)
    None => 0
  }
}

///|
fn scan_format(ctx : Context, chars : Array[Char]) -> Unit raise FormatEnd {
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\\' {
      i += emit_escape(ctx.out, chars, i)
      continue
    }
    if c != '%' {
      push_char_utf8(ctx.out, c)
      i += 1
      continue
    }
    let spec_start = i
    let mut j = i + 1
    let mut minus = false
    let mut plus = false
    let mut space = false
    let mut zero = false
    let mut alt = false
    while j < chars.length() {
      match chars[j] {
        '-' => minus = true
        '+' => plus = true
        ' ' => space = true
        '0' => zero = true
        '#' => alt = true
        _ => break
      }
      j += 1
    }
    let mut width : Int32? = None
    if j < chars.length() && chars[j] == '*' {
      let v = ctx.integer()
      // Padding is materialized in memory, so widths are capped well below
      // INT_MAX; GNU would print the gigabytes of spaces instead.
      if v > MAX_WIDTH.to_int64() || v < -MAX_WIDTH.to_int64() {
        raise Invalid("printf: invalid field width: '\{v}'")
      }
      if v < 0 {
        minus = true
        width = Some((-v).to_int())
      } else {
        width = Some(v.to_int())
      }
      j += 1
    } else {
      let (n, end) = field_digits(chars, j, "field width")
      if end != j {
        width = Some(n)
        j = end
      }
    }
    let mut prec : Int32? = None
    if j < chars.length() && chars[j] == '.' {
      j += 1
      if j < chars.length() && chars[j] == '*' {
        let v = ctx.integer()
        // Precision materializes zeros in memory, so it shares the width cap.
        if v > MAX_WIDTH.to_int64() {
          raise Invalid("printf: invalid precision: '\{v}'")
        }
        // Any negative precision means the precision is omitted.
        prec = if v < 0 { None } else { Some(v.to_int()) }
        j += 1
      } else {
        let (n, end) = field_digits(chars, j, "precision")
        prec = Some(n)
        j = end
      }
    }
    if j >= chars.length() {
      raise Invalid("printf: missing conversion specifier at end of format")
    }
    let conv = chars[j]
    i = j + 1
    if !spec_valid(conv, minus, plus, space, zero, alt, width, prec) {
      let sb = StringBuilder()
      for k in spec_start..<i {
        sb.write_char(chars[k])
      }
      raise Invalid("printf: \{sb}: invalid conversion specification")
    }
    match conv {
      '%' => ctx.out.push(b'%')
      'd' | 'i' => {
        // A missing argument formats as zero without a diagnostic.
        let n = ctx.integer()
        emit_signed(ctx, n, width, prec, minus, plus, space, zero)
      }
      'u' | 'o' | 'x' | 'X' => {
        let n = ctx.integer(unsigned=true)
        let radix = match conv {
          'u' => 10
          'o' => 8
          _ => 16
        }
        emit_unsigned(
          ctx,
          n.reinterpret_as_uint64(),
          radix,
          conv == 'X',
          alt && conv != 'u',
          width,
          prec,
          minus,
          zero,
        )
      }
      's' | 'c' => {
        // Both conversions operate on bytes, even inside a UTF-8 sequence.
        let arg = ctx.next_arg().unwrap_or("")
        let bytes = if conv == 'c' && arg == "" {
          b"\x00"
        } else {
          @utf8.encode(arg)
        }
        let limit = if conv == 'c' {
          1
        } else {
          prec.unwrap_or(bytes.length()).min(bytes.length())
        }
        emit_padded_bytes(ctx.out, bytes[:limit], width, minus)
      }
      'b' => {
        let arg = ctx.next_arg().unwrap_or("")
        emit_b(ctx, arg)
      }
      'q' =>
        if ctx.next_arg() is Some(arg) {
          push_string_utf8(ctx.out, shell_quote(arg))
        }
      'f' | 'F' | 'e' | 'E' | 'g' | 'G' | 'a' | 'A' => {
        let x = match ctx.next_arg() {
          Some(arg) => parse_float_arg(ctx, arg)
          None => @numfmt.zero()
        }
        emit_float(ctx, conv, x, width, prec, minus, plus, space, zero, alt)
      }
      _ => raise Invalid("printf: %\{conv}: invalid conversion specification")
    }
  }
}
