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
fn unit(
  suffix : StringView,
  measure : Measure,
  option : String,
  raw : String,
) -> (Int32, UInt64) raise Failure {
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
  (power, base)
}

///|
fn magnitude(
  raw : String,
  input : StringView,
  measure : Measure,
  option : String,
) -> (UInt64, Bool, String?) raise Failure {
  let text = input.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = text is ['-', ..]
  if negative && measure is Block {
    raise Invalid.failure(option, raw)
  }
  let digits = if text is ['+' | '-', .. rest] { rest } else { text }
  let limit = match measure {
    Block => 0xffffffffffffffffUL
    Threshold =>
      if negative {
        0x8000000000000000UL
      } else {
        0x7fffffffffffffffUL
      }
  }
  let (radix, start) = match digits {
    ['0', 'x' | 'X', '0'..<='9' | 'a'..<='f' | 'A'..<='F', ..] => (16, 2)
    ['0', 'b' | 'B', '0' | '1', ..] => (2, 2)
    ['0', ..] => (8, 0)
    _ => (10, 0)
  }
  let base = radix.to_uint64()
  let cutoff = limit / base
  let last_digit = limit % base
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
    let d = digit.to_uint64()
    if amount > cutoff || (amount == cutoff && d > last_digit) {
      overflow = true
    } else if !overflow {
      amount = amount * base + d
    }
    i += 1
  }
  let suffix = digits[i:]
  let implicit = i == start
  if implicit {
    // Bare units cannot have a sign or leading whitespace.
    let allowed = match measure {
      Block => "eEgGkKmMpPtTyYzZ"
      Threshold => "kKmMGTPEZYRQ"
    }
    guard !input.is_empty() &&
      input.length() == digits.length() &&
      allowed.contains(input[0:1]) else {
      raise Invalid.failure(option, raw)
    }
    amount = 1UL
  } else if measure is Block && amount == 0UL {
    raise Invalid.failure(option, raw)
  }
  // A zero block size precedes a suffix error, which precedes overflow.
  let (power, base) = if suffix.is_empty() {
    (0, 1UL)
  } else {
    unit(suffix, measure, option, raw)
  }
  if overflow {
    raise Overflow.failure(option, raw)
  }
  let cutoff = limit / base
  for _ in 0..<power {
    if amount > cutoff {
      raise Overflow.failure(option, raw)
    }
    amount *= base
  }
  let label = if implicit && measure is Block {
    let ending = suffix[1:]
    let symbol = unit_symbol(power, ending == "B")
    Some(if ending == "D" { symbol } else { symbol + ending.to_owned() })
  } else {
    None
  }
  (amount, negative, label)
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
  match magnitude(text, spec, Block, option) {
    (amount, _, None) => Fixed(amount)
    (amount, _, Some(label)) => Labelled(amount, label)
  }
}

///|
pub fn threshold(text : String, option~ : String) -> Int64 raise Failure {
  let (amount, negative, _) = magnitude(text, text[:], Threshold, option)
  if text.has_prefix("-") && amount == 0UL {
    raise Failure("invalid --threshold argument '-0'")
  }
  if negative {
    -amount.reinterpret_as_int64()
  } else {
    amount.reinterpret_as_int64()
  }
}
