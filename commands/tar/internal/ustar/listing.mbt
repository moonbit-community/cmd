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
  fn owner(offset : Int32, id : Int32) -> String raise {
    if !numeric_owner {
      let name = text(header, offset, 32)
      if name != "" {
        return name
      }
    }
    number(header[id:id + 8]).to_string()
  }
  let owners = owner(265, 108) + "/" + owner(297, 116)
  let size = if kind is (b'3' | b'4') {
    number(header[329:337]).to_string() +
    "," +
    number(header[337:345]).to_string()
  } else {
    number(header[124:136]).to_string()
  }
  let date = zone.at_unix(
    match source_mtime {
      Some(seconds) => seconds
      None => number(header[136:148])
    },
  )
  let timestamp = @time_zone.format(
    date,
    if full_time {
      "%Y-%m-%d %H:%M:%S"
    } else {
      "%Y-%m-%d %H:%M"
    },
  )
  let target = match kind {
    b'1' => b" link to " + quote_target(field_bytes(header, 157, 100))
    b'2' => b" -> " + quote_target(field_bytes(header, 157, 100))
    _ => b""
  }
  let gap = (19 - @utf8.encode(owners).length() - size.length()).max(1)
  @utf8.encode(
    permissions + " " + owners + " ".repeat(gap) + size + " " + timestamp + " ",
  ) +
  display_name +
  target
}
