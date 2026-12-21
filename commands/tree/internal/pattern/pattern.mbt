///|
#derive(Eq)
priv enum PatternToken {
  Literal(Byte)
  Any
  Star
  DoubleStar
  Class(Bool, Array[(Byte, Byte)])
  Invalid
}

///|
pub struct Pattern {
  priv alternatives : Array[Array[PatternToken]]
  priv invalid : Bool
}

///|
fn fold_byte(byte : Byte, ignore_case : Bool) -> Byte {
  if ignore_case && byte >= b'A' && byte <= b'Z' {
    (byte.to_int() + 32).to_byte()
  } else {
    byte
  }
}

///|
pub fn compile_pattern(value : String, ignore_case : Bool) -> Pattern {
  let alternatives : Array[Array[PatternToken]] = []
  let parts = value.split("|").map(part => part.to_owned()).collect()
  if parts.length() > 1 && parts.any(part => part == "") {
    return { alternatives, invalid: true, }
  }
  for part in parts {
    let bytes = @utf8.encode(part)
    let tokens : Array[PatternToken] = []
    let mut index = 0
    while index < bytes.length() {
      let byte = bytes[index]
      index += 1
      match byte {
        b'*' =>
          if index < bytes.length() && bytes[index] == b'*' {
            tokens.push(DoubleStar)
            index += 1
          } else {
            tokens.push(Star)
          }
        b'?' => tokens.push(Any)
        b'\\' => {
          if index == bytes.length() {
            tokens.push(Invalid)
            break
          }
          tokens.push(Literal(fold_byte(bytes[index], ignore_case)))
          index += 1
        }
        b'[' => {
          let negate = index < bytes.length() && bytes[index] == b'^'
          if negate {
            index += 1
          }
          let ranges : Array[(Byte, Byte)] = []
          while index < bytes.length() && bytes[index] != b']' {
            if bytes[index] == b'\\' {
              index += 1
            }
            if index == bytes.length() {
              break
            }
            let first = fold_byte(bytes[index], ignore_case)
            index += 1
            let last = if index < bytes.length() && bytes[index] == b'-' {
              index += 1
              if index < bytes.length() && bytes[index] == b'\\' {
                index += 1
              }
              if index == bytes.length() {
                break
              }
              let last = fold_byte(bytes[index], ignore_case)
              index += 1
              last
            } else {
              first
            }
            ranges.push((first, last))
          }
          if index == bytes.length() {
            tokens.push(Invalid)
            break
          }
          index += 1
          tokens.push(Class(negate, ranges))
        }
        _ => tokens.push(Literal(fold_byte(byte, ignore_case)))
      }
    }
    alternatives.push(tokens)
  }
  { alternatives, invalid: false, }
}

///|
// A reached malformed pattern returns -1. Only -P and -I accept that result.
fn pattern_at(
  tokens : Array[PatternToken],
  name : Bytes,
  position : Int32,
  index : Int32,
  directory : Bool,
  cache : Map[Int32, Array[Int32]],
) -> Int32 {
  if position == tokens.length() {
    if index == name.length() {
      1
    } else {
      0
    }
  } else {
    match tokens[position] {
      Invalid => -1
      Literal(b'/') if position + 1 == tokens.length() && index == name.length() =>
        if directory {
          1
        } else {
          0
        }
      Literal(byte) =>
        if index < name.length() && byte == name[index] {
          pattern_at(tokens, name, position + 1, index + 1, directory, cache)
        } else {
          0
        }
      Any =>
        if index < name.length() {
          pattern_at(tokens, name, position + 1, index + 1, directory, cache)
        } else {
          0
        }
      Class(negate, ranges) =>
        if index == name.length() {
          0
        } else {
          let included = ranges.any(range => {
            name[index] >= range.0 && name[index] <= range.1
          })
          if included != negate {
            pattern_at(tokens, name, position + 1, index + 1, directory, cache)
          } else {
            0
          }
        }
      Star | DoubleStar => {
        let double = tokens[position] == DoubleStar
        if position + 1 == tokens.length() {
          if !double {
            for i in index..<name.length() {
              if name[i] == b'/' {
                return 0
              }
            }
          }
          return 1
        }
        // Only stars branch. Anchored directory rules can have long
        // literal prefixes, so allocate rows just for stars we reach.
        let row = cache.get_or_init(position, () => {
          Array::make(name.length() + 1, 2)
        })
        if row[index] != 2 {
          return row[index]
        }
        let skip_separator = double &&
          position > 0 &&
          tokens[position - 1] == Literal(b'/') &&
          position + 2 < tokens.length() &&
          tokens[position + 1] == Literal(b'/')
        let mut cursor = index
        let mut found = 0
        while found == 0 {
          found = pattern_at(
            tokens,
            name,
            position + 1,
            cursor,
            directory,
            cache,
          )
          if found != 0 || cursor == name.length() {
            break
          }
          if skip_separator {
            found = pattern_at(
              tokens,
              name,
              position + 2,
              cursor,
              directory,
              cache,
            )
          }
          // For a non-final star tree stops at the next separator after
          // advancing, even when the star starts on a separator itself.
          if !double && cursor > index && name[cursor] == b'/' {
            break
          }
          cursor += 1
          if double {
            while cursor < name.length() && name[cursor] != b'/' {
              cursor += 1
            }
          }
        }
        row[index] = found
        found
      }
    }
  }
}

///|
pub fn matches_any(
  patterns : Array[Pattern],
  value : String,
  directory : Bool,
  ignore_case : Bool,
) -> Bool {
  guard !patterns.is_empty() else { return false }
  let name = match_bytes(value, ignore_case)
  patterns.any(pattern => pattern.result(name, directory) != 0)
}

///|
fn match_bytes(value : String, ignore_case : Bool) -> Bytes {
  let bytes = @utf8.encode(value)
  if ignore_case {
    Bytes::makei(bytes.length(), i => fold_byte(bytes[i], true))
  } else {
    bytes
  }
}

///|
fn Pattern::result(self : Pattern, name : Bytes, directory : Bool) -> Int32 {
  if self.invalid {
    return -1
  }
  for alternative in self.alternatives {
    let result = pattern_at(alternative, name, 0, 0, directory, Map([]))
    if result != 0 {
      return result
    }
  }
  0
}
