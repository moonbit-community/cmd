///|
#derive(Eq, Compare)
pub(all) enum Optimization {
  Traditional
  Basic
  TypeFirst
  ByCost
}

///|
pub fn Optimization::parse(level : StringView) -> Optimization raise ParseError {
  guard !level.is_empty() else {
    raise ParseError(
      "The -O option must be immediately followed by a decimal integer",
    )
  }
  guard level[0] is ('0'..<='9') else {
    raise ParseError("Please specify a decimal number immediately after -O")
  }
  guard level.iter().all(c => c is ('0'..<='9')) else {
    raise ParseError("Invalid optimisation level \{level}")
  }
  let digits = level.trim_start(chars="0")
  if digits.is_empty() {
    return Traditional
  }
  let value = @string.parse_uint64(digits, radix=10) catch {
    _ =>
      raise ParseError(
        "Invalid optimisation level \{level}: Numerical result out of range",
      )
  }
  match value {
    1UL => Basic
    2UL => TypeFirst
    3UL..<65536UL => ByCost
    _ =>
      raise ParseError(
        "Optimisation level \{value} is too high.  If you want to find files very quickly, consider using GNU locate.",
      )
  }
}

///|
#derive(Eq, Compare)
priv enum Cost {
  NoIo
  InodeNumber
  FileType
  Stat
  Access
  SideEffect
}

///|
fn pattern_rate(pattern : String, regex~ : Bool = false) -> Float {
  if pattern.iter().any(c => c is ('*' | '?' | '[') || (regex && c == '.')) {
    0.8
  } else {
    0.1
  }
}

///|
fn age_rate(days : Int64) -> Float {
  if days <= 0L {
    0.01
  } else if days > 100L {
    0.3
  } else {
    0.39
  }
}

///|
fn Parser::timestamp_rate(self : Parser, stamp : @fsops.FileTimestamp) -> Float {
  let day_start = self.daystart.unwrap_or(self.now).seconds - 86400L
  // findutils converts this age to a C int before estimating selectivity.
  age_rate(((day_start - stamp.seconds) / 86400L).to_int().to_int64())
}

///|
fn file_type_rate(types : Set[Byte]) -> Float {
  types
  .iter()
  .fold(init=(0.0 : Float), (sum, kind) => {
    sum +
    (match kind {
      b'b' => 0.000888
      b'c' => 0.000443
      b'd' => 0.0922
      b'f' => 0.875
      b'l' => 0.0311
      b'p' => 0.000007554
      b's' => 0.0000159
      _ => abort("unparsed file type")
    })
  })
}
