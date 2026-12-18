///|
priv struct Block {
  version : Byte
  times : BytesView
  indices : BytesView
  records : BytesView
  names : BytesView
  indicators : BytesView
  rest : BytesView
}

///|
/// Check both headers, even when x/time will skip the 32-bit history.
fn block(data : BytesView, width : Int32) -> Block raise {
  guard data
    is [
      b'T',
      b'Z',
      b'i',
      b'f',
      version,
      u64be(_),
      u56be(_),
      i32be(utc),
      i32be(standard),
      i32be(leaps),
      i32be(times),
      i32be(types),
      i32be(chars),
      .. payload,
    ] else {
    fail("invalid TZif header")
  }
  guard utc >= 0 &&
    standard >= 0 &&
    leaps >= 0 &&
    times >= 0 &&
    types > 0 &&
    types <= 256 &&
    chars >= 0 else {
    fail("invalid TZif counts")
  }
  guard leaps == 0 else { fail("leap-second TZif data is unsupported") }
  guard (utc == 0 || utc == types) && (standard == 0 || standard == types) else {
    fail("invalid TZif indicators")
  }
  // Bound the entire block before computing any slice with Int32 arithmetic.
  let length = times.to_int64() * (width + 1).to_int64() +
    (types * 6 + utc + standard).to_int64() +
    chars.to_int64()
  guard length <= payload.length().to_int64() else {
    fail("truncated TZif block")
  }
  let indices = times * width
  let records = indices + times
  let names = records + types * 6
  let end = length.to_int()
  {
    version,
    times: payload[:indices],
    indices: payload[indices:records],
    records: payload[records:names],
    names: payload[names:names + chars],
    indicators: payload[names + chars:end],
    rest: payload[end:],
  }
}

///|
fn decode(data : Bytes) -> Zone raise {
  let first = block(data[:], 4)
  let history = match first.version {
    b'\x00' => first
    b'2' | b'3' | b'4' => {
      guard first.rest.get(4) == Some(first.version) else {
        fail("inconsistent TZif version")
      }
      block(first.rest, 8)
    }
    _ => fail("unsupported TZif version")
  }
  // x/time replaces nonstandard designations with numeric offsets. Preserve
  // those bytes here, and only build a second history for legacy inputs.
  if history.names
    .iter()
    .all(b => {
      b is (b'\x00' | b'A'..<=b'Z' | b'a'..<=b'z' | b'0'..<=b'9' | b'+' | b'-')
    }) {
    try @time.Zone::from_tzif("TZ", data[:]) catch {
      _ => ()
    } noraise {
      zone => return { implementation: Tzif(zone), }
    }
  }
  { implementation: Compatible(history.compatibility()), }
}

///|
fn Block::compatibility(self : Block) -> Compatibility raise {
  for indicator in self.indicators {
    guard indicator <= 1 else { fail("invalid TZif indicator flag") }
  }
  let types : Array[Offset] = []
  for records = self.records; !records.is_empty(); {
    guard records is [i32be(seconds), dst, index, .. rest] else {
      fail("truncated TZif block")
    }
    guard dst <= 1 else { fail("invalid TZif DST flag") }
    let start = index.to_int()
    guard start < self.names.length() else {
      fail("invalid TZif abbreviation index")
    }
    let name = self.names[start:]
    guard name.find(b"\x00") is Some(end) else {
      fail("unterminated TZif abbreviation")
    }
    types.push(Offset::new(seconds, @utf8.decode(name[:end]), dst=dst != 0))
    continue rest
  }
  let transitions : Array[(Int64, Int32)] = Array(
    capacity=self.indices.length(),
  )
  let mut times = self.times
  for index in self.indices {
    let (instant, rest) = match (self.version, times) {
      (b'\x00', [i32be(t), .. rest]) => (t.to_int64(), rest)
      (_, [i64be(t), .. rest]) => (t, rest)
      _ => fail("truncated TZif block")
    }
    guard index.to_int() < types.length() &&
      (
        transitions.is_empty() ||
        transitions[transitions.length() - 1].0 < instant
      ) else {
      fail("invalid TZif transition")
    }
    transitions.push((instant, index.to_int()))
    times = rest
  }
  let future = if self.version == 0 {
    None
  } else {
    guard self.rest is [b'\n', .. text, b'\n'] else {
      fail("invalid TZif footer")
    }
    if text.is_empty() {
      None
    } else {
      Some(parse_rules(@utf8.decode(text)))
    }
  }
  Compatibility::new(types, transitions, future)
}
