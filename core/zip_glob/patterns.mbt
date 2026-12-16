///|
priv enum Token {
  Literal(Byte)
  Any
  Star
  Class(FixedArray[Bool])
}

///|
struct Patterns {
  names : ArrayView[String]
  exact : Map[Bytes, Int32]
  wild : Array[(Int32, Array[Token])]
  matched : Array[Bool]
  insensitive : Bool
  stop_dirs : Bool
}

///|
fn fold(byte : Byte, insensitive : Bool) -> Byte {
  if insensitive && byte >= b'A' && byte <= b'Z' {
    (byte.to_int() + 32).to_byte()
  } else {
    byte
  }
}

///|
fn key(bytes : Bytes, insensitive : Bool) -> Bytes {
  if insensitive {
    Bytes::makei(bytes.length(), i => fold(bytes[i], true))
  } else {
    bytes
  }
}

///|
fn last_wildcard(bytes : Bytes) -> Int32 {
  let mut last = -1
  let mut i = 0
  while i < bytes.length() {
    match bytes[i] {
      b'\\' => i += 1
      b'*' | b'?' | b'[' => last = i
      _ => ()
    }
    i += 1
  }
  last
}

///|
fn compile(bytes : Bytes, insensitive : Bool, last : Int32) -> Array[Token]? {
  let tokens = []
  let mut i = 0
  while i < bytes.length() {
    let ch = bytes[i]
    i += 1
    match ch {
      b'*' => {
        tokens.push(Star)
        // After the final star Info-ZIP compares a literal suffix, including
        // any backslashes it contains.
        if i - 1 == last {
          for byte in bytes[i:] {
            tokens.push(Literal(fold(byte, insensitive)))
          }
          break
        }
      }
      b'?' => tokens.push(Any)
      b'\\' => {
        guard i < bytes.length() else { return None }
        tokens.push(Literal(fold(bytes[i], insensitive)))
        i += 1
      }
      b'[' => {
        let negate = bytes.get(i) is Some(b'!' | b'^')
        if negate {
          i += 1
        }
        let chars = FixedArray::make(256, negate)
        let mut escaped = bytes.get(i) == Some(b'-')
        let mut start = 0
        while i < bytes.length() {
          let c = bytes[i]
          if !escaped && c == b']' {
            break
          }
          if !escaped && c == b'\\' {
            escaped = true
          } else if !escaped && c == b'-' {
            start = bytes[i - 1].to_int()
          } else {
            if bytes.get(i + 1) != Some(b'-') {
              let first = if start == 0 { c.to_int() } else { start }
              for code = first; code <= c.to_int(); code = code + 1 {
                chars[fold(code.to_byte(), insensitive).to_int()] = !negate
              }
            }
            escaped = false
            start = 0
          }
          i += 1
        }
        guard i < bytes.length() else { return None }
        i += 1
        tokens.push(Class(chars))
      }
      _ => tokens.push(Literal(fold(ch, insensitive)))
    }
  }
  Some(tokens)
}

///|
fn matches(tokens : Array[Token], bytes : Bytes, stop_dirs : Bool) -> Bool {
  let mut token = 0
  let mut pos = 0
  let mut after_star = -1
  let mut restart = 0
  while pos < bytes.length() {
    let accepts = match tokens.get(token) {
      Some(Star) => {
        token += 1
        after_star = token
        restart = pos
        continue
      }
      Some(Literal(byte)) => byte == bytes[pos]
      Some(Class(chars)) =>
        (!stop_dirs || bytes[pos] != b'/') && chars[bytes[pos].to_int()]
      Some(Any) => !stop_dirs || bytes[pos] != b'/'
      None => false
    }
    if accepts {
      token += 1
      pos += 1
      continue
    }
    guard after_star >= 0 && !(stop_dirs && bytes[restart] == b'/') else {
      return false
    }
    restart += 1
    pos = restart
    token = after_star
  }
  token == tokens.length() ||
  (token + 1 == tokens.length() && tokens[token] is Star)
}

///|
pub fn Patterns::new(
  names : ArrayView[String],
  insensitive~ : Bool,
  literal~ : Bool = false,
  stop_dirs~ : Bool = false,
) -> Patterns {
  let exact = Map([])
  let wild = []
  for index, name in names {
    let bytes = @utf8.encode(name)
    let last = last_wildcard(bytes)
    if literal || (last < 0 && bytes.find(b"\\") is None) {
      ignore(exact.get_or_init(key(bytes, insensitive), () => index))
    } else if compile(bytes, insensitive, last) is Some(tokens) {
      wild.push((index, tokens))
    }
  }
  {
    names,
    exact,
    wild,
    matched: Array::make(names.length(), false),
    insensitive,
    stop_dirs,
  }
}

///|
fn Patterns::index(self : Patterns, bytes : Bytes) -> Int32? {
  let bytes = key(bytes, self.insensitive)
  let exact = self.exact.get(bytes).unwrap_or(self.names.length())
  for (i, tokens) in self.wild {
    if i >= exact {
      break
    }
    if matches(tokens, bytes, self.stop_dirs) {
      return Some(i)
    }
  }
  if exact == self.names.length() {
    None
  } else {
    Some(exact)
  }
}

///|
pub fn Patterns::matches(self : Patterns, bytes : Bytes) -> Bool {
  self.index(bytes) is Some(_)
}

///|
pub fn Patterns::credit(self : Patterns, bytes : Bytes) -> Bool {
  guard self.index(bytes) is Some(i) else { return false }
  self.matched[i] = true
  true
}

///|
pub fn Patterns::unmatched(self : Patterns) -> Array[String] {
  let result = []
  for i, name in self.names {
    if !self.matched[i] {
      result.push(name)
    }
  }
  result
}
