///|
priv enum Token {
  Literal(Byte)
  Any
  Star
  ComponentStar
  RestOfComponent
  Tail(BytesView)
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
  if insensitive && bytes.iter().any(c => c is (b'A'..<=b'Z')) {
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
fn compile(
  bytes : Bytes,
  insensitive : Bool,
  stop_dirs : Bool,
  last : Int32,
) -> Array[Token]? {
  let tokens = []
  let mut i = 0
  while i < bytes.length() {
    let ch = bytes[i]
    i += 1
    match ch {
      b'*' => {
        if stop_dirs {
          if bytes.get(i) != Some(b'*') {
            // A final '*' or one followed by a literal slash consumes the
            // rest of this component without discarding a preceding '**'.
            if i == bytes.length() ||
              bytes[i] == b'/' ||
              bytes[i:].has_prefix(b"\\/") {
              tokens.push(RestOfComponent)
            } else {
              tokens.push(ComponentStar)
            }
            continue
          }
          i += 1
        }
        // Info-ZIP compares the literal suffix of an unrestricted final
        // star in one step, including any backslashes it contains.
        if i - 1 == last {
          tokens.push(Tail(key(bytes, insensitive)[i:]))
          break
        }
        tokens.push(Star)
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
  let mut star = None
  let mut restart = 0
  while pos < bytes.length() {
    let accepts = match tokens.get(token) {
      Some(Tail(suffix)) => return bytes[pos:].has_suffix(suffix)
      Some(RestOfComponent) => {
        while pos < bytes.length() && bytes[pos] != b'/' {
          pos += 1
        }
        token += 1
        continue
      }
      Some(ComponentStar) if bytes[pos] == b'/' => return false
      Some(Star | ComponentStar) => {
        star = Some(token)
        token += 1
        restart = pos
        continue
      }
      Some(Literal(byte)) => byte == bytes[pos]
      Some(Class(chars)) => chars[bytes[pos].to_int()]
      Some(Any) => !stop_dirs || bytes[pos] != b'/'
      None => false
    }
    if accepts {
      token += 1
      pos += 1
      continue
    }
    guard star is Some(i) &&
      !(tokens[i] is ComponentStar && bytes.get(restart + 1) == Some(b'/')) else {
      return false
    }
    restart += 1
    pos = restart
    token = i + 1
  }
  match tokens.get(token) {
    None => true
    Some(Tail(suffix)) => suffix.is_empty()
    Some(RestOfComponent) => token + 1 == tokens.length()
    _ => false
  }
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
    let last = if literal { -1 } else { last_wildcard(bytes) }
    if literal || (last < 0 && bytes.find(b"\\") is None) {
      ignore(exact.get_or_init(key(bytes, insensitive), () => index))
    } else if compile(bytes, insensitive, stop_dirs, last) is Some(tokens) {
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
  if self.names.is_empty() {
    return None
  }
  let bytes = key(bytes, self.insensitive)
  let exact = if self.exact.is_empty() { None } else { self.exact.get(bytes) }
  for (i, tokens) in self.wild {
    if exact is Some(first) && i >= first {
      break
    }
    if matches(tokens, bytes, self.stop_dirs) {
      return Some(i)
    }
  }
  exact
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
