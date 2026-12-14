///|
fn mode_string(kind : Byte, mode : Int32) -> String {
  let output = StringBuilder()
  output.write_char(
    match kind {
      b'1' => 'h'
      b'2' => 'l'
      b'3' => 'c'
      b'4' => 'b'
      b'5' => 'd'
      b'6' => 'p'
      _ => '-'
    },
  )
  for group in 0..<3 {
    let bits = mode >> ((2 - group) * 3)
    output.write_char(if (bits & 4) != 0 { 'r' } else { '-' })
    output.write_char(if (bits & 2) != 0 { 'w' } else { '-' })
    let execute = (bits & 1) != 0
    let special = (mode & (0o4000 >> group)) != 0
    output.write_char(
      match (special, execute) {
        (true, true) => if group == 2 { 't' } else { 's' }
        (true, false) => if group == 2 { 'T' } else { 'S' }
        (false, true) => 'x'
        _ => '-'
      },
    )
  }
  output.to_string()
}

///|
pub fn Entry::strip_name(self : Entry, count : Int32) -> String {
  if count == 0 {
    return self.name
  }
  let mut rest = self.name.trim_start(chars="/")
  for i = 0; i < count; i = i + 1 {
    guard rest.split_once("/") is Some((_, tail)) else { return "" }
    rest = tail.trim_start(chars="/")
  }
  rest.to_owned()
}

///|
pub fn Entry::describe(
  self : Entry,
  zone : @time_zone.Zone,
  numeric_owner~ : Bool,
  full_time~ : Bool,
  source_mtime? : Int64,
  display_name~ : Bytes,
  quote_target~ : (BytesView) -> Bytes,
) -> Bytes raise {
  let header = self.header
  let kind = header[156]
  let permissions = mode_string(kind, number(header[100:108]).to_int())
  let attrs = self.attributes
  fn owner(
    offset : Int32,
    id : Int32,
    label : String?,
    numeric : Int64?,
  ) -> String raise {
    if !numeric_owner {
      let name = match label {
        Some(value) => value
        None => text(header, offset, 32)
      }
      if name != "" {
        return name
      }
    }
    match numeric {
      Some(value) => value.to_string()
      None => number(header[id:id + 8]).to_string()
    }
  }
  let owners = owner(265, 108, attrs.user, attrs.uid) +
    "/" +
    owner(297, 116, attrs.group, attrs.gid)
  let size = if kind is (b'3' | b'4') {
    number(header[329:337]).to_string() +
    "," +
    number(header[337:345]).to_string()
  } else if self.content is Regular(payload) {
    payload.length().to_string()
  } else {
    "0"
  }
  let (seconds, nanos) = match (source_mtime, attrs.mtime) {
    (Some(seconds), _) => (seconds, 0)
    (_, Some(stored)) => stored
    _ => (number(header[136:148]), 0)
  }
  let date = zone.at_unix(seconds)
  let timestamp = @time_zone.format(
    date,
    if full_time {
      "%Y-%m-%d %H:%M:%S"
    } else {
      "%Y-%m-%d %H:%M"
    },
  )
  let fraction = if full_time && nanos != 0 {
    "." + nanos.to_string().pad_start(9, '0').trim_end(chars="0").to_owned()
  } else {
    ""
  }
  let target = if kind is (b'1' | b'2') {
    let value = match attrs.link {
      Some(name) => @utf8.encode(name)[:]
      None => field_bytes(header, 157, 100)
    }
    (if kind == b'1' { b" link to " } else { b" -> " }) + quote_target(value)
  } else {
    b""
  }
  let gap = (19 - @utf8.encode(owners).length() - size.length()).max(1)
  @utf8.encode(
    permissions +
    " " +
    owners +
    " ".repeat(gap) +
    size +
    " " +
    timestamp +
    fraction +
    " ",
  ) +
  display_name +
  target
}
