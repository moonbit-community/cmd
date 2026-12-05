///|
pub(all) enum UnitSize {
  Fixed(UInt64)
  Labelled(UInt64, String)
  Human
  Si
}

///|
priv enum Measure {
  Block
  Threshold
}

///|
priv enum SizeError {
  Invalid
  Suffix
  Overflow
}

///|
fn SizeError::failure(
  self : SizeError,
  option : String,
  text : String,
) -> Failure {
  let arg = option + " argument '" + text + "'"
  Failure(
    match self {
      Invalid => "invalid " + arg
      Suffix => "invalid suffix in " + arg
      Overflow => arg + " too large"
    },
  )
}

///|
fn magnitude(
  raw : String,
  input : StringView,
  measure : Measure,
  option : String,
) -> (UInt64, String) raise Failure {
  let text = input.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = text is ['-', ..]
  if negative && measure is Block {
    raise Invalid.failure(option, raw)
  }
  let digits = if text is ['+' | '-', .. rest] { rest } else { text }
  let (radix, start) = match digits {
    ['0', 'x' | 'X', '0'..<='9' | 'a'..<='f' | 'A'..<='F', ..] => (16, 2)
    ['0', 'b' | 'B', '0' | '1', ..] => (2, 2)
    ['0', ..] => (8, 0)
    _ => (10, 0)
  }
  let limit = match measure {
    Block => 0xffffffffffffffffUL
    Threshold =>
      if negative {
        0x8000000000000000UL
      } else {
        0x7fffffffffffffffUL
      }
  }
  let mut i = start
  let mut amount = 0UL
  let mut overflow = false
  while i < digits.length() {
    let digit = match digits[i] {
      '0'..<='9' as c => c.to_int() - 48
      'A'..<='F' as c => c.to_int() - 55
      'a'..<='f' as c => c.to_int() - 87
      _ => break
    }
    if digit >= radix {
      break
    }
    // Finish scanning overflowing digits so an invalid suffix keeps precedence.
    if amount > (limit - digit.to_uint64()) / radix.to_uint64() {
      overflow = true
    } else if !overflow {
      amount = amount * radix.to_uint64() + digit.to_uint64()
    }
    i += 1
  }
  let implicit = i == start
  let suffix = digits[i:]
  if implicit {
    // With no numeric conversion, GNU checks the first byte of the original
    // operand. A sign or whitespace before a bare unit is an invalid number.
    let allowed = match measure {
      Block => "eEgGkKmMpPtTyYzZ0"
      Threshold => "kKmMGTPEZYRQ0"
    }
    guard !input.is_empty() && input == digits && allowed.contains(input[0:1]) else {
      raise Invalid.failure(option, raw)
    }
    amount = 1UL
  }
  // GNU block sizes reject a zero result before reporting a suffix error.
  if measure is Block && amount == 0UL && !overflow {
    raise Invalid.failure(option, raw)
  }
  let mut label = ""
  if !suffix.is_empty() {
    let power = match suffix[0] {
      'k' | 'K' => 1
      'm' | 'M' => 2
      'g' if measure is Block => 3
      'G' => 3
      't' if measure is Block => 4
      'T' => 4
      'P' => 5
      'E' => 6
      'Z' => 7
      'Y' => 8
      'R' if measure is Threshold => 9
      'Q' if measure is Threshold => 10
      _ => raise Suffix.failure(option, raw)
    }
    let base = match suffix[1:] {
      "" | "iB" => 1024UL
      "B" | "D" => 1000UL
      _ => raise Suffix.failure(option, raw)
    }
    for _ in 0..<power {
      if amount > limit / base {
        overflow = true
        break
      }
      amount *= base
    }
    if implicit && measure is Block && !overflow {
      let unit = if power == 1 && suffix[1:] == "B" {
        "k"
      } else {
        " KMGTPE"[power:power + 1].to_owned()
      }
      label = unit +
        (if suffix[1:] is ("iB" | "B") { suffix[1:].to_owned() } else { "" })
    }
  }
  if overflow {
    raise Overflow.failure(option, raw)
  }
  (amount, label)
}

///|
pub fn parse(text : String, option~ : String) -> UnitSize raise Failure {
  let spec = if text is ['\'', .. rest] { rest } else { text[:] }
  if !spec.is_empty() {
    if "human-readable".has_prefix(spec) {
      return Human
    }
    if "si".has_prefix(spec) {
      return Si
    }
  }
  let (amount, label) = magnitude(text, spec, Block, option)
  if label == "" {
    Fixed(amount)
  } else {
    Labelled(amount, label)
  }
}

///|
pub fn threshold(text : String, option~ : String) -> Int64 raise Failure {
  let (amount, _) = magnitude(text, text[:], Threshold, option)
  if text.has_prefix("-") && amount == 0UL {
    raise Failure("invalid --threshold argument '-0'")
  }
  if text.trim_start(chars=" \t\n\r\u000b\u000c").has_prefix("-") {
    -amount.reinterpret_as_int64()
  } else {
    amount.reinterpret_as_int64()
  }
}
