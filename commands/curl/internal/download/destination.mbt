///|
pub struct Destination {
  priv host : String
  priv port : UInt16?
  priv target : String
  priv target_port : UInt16?
  priv resolve : Bool
}

///|
pub fn Destination::parse(
  value : String,
  resolve~ : Bool,
) -> Destination raise TransferError {
  let error = invalid_url("invalid connection mapping")
  fn port(s : StringView) -> UInt16? raise TransferError {
    if s == "" {
      return None
    }
    let number = @string.parse_int(s) catch { _ => raise error }
    guard number > 0 && number <= 65535 else { raise error }
    Some(number.to_uint16())
  }
  let mut position = 0
  let fields = []
  while position <= value.length() {
    let start = position
    if position < value.length() && value[position] == '[' {
      guard value[position:].find("]") is Some(end) else { raise error }
      position += end + 1
    }
    while position < value.length() && value[position] != ':' {
      position += 1
    }
    fields.push(value[start:position])
    position += 1
  }
  guard fields.length() == (if resolve { 3 } else { 4 }) else { raise error }
  let target = fields[2].trim(chars="[]").to_owned()
  if resolve {
    guard fields[0] != "" && fields[1] != "" else { raise error }
    ignore(@address.IpAddr(target)) catch {
      _ => raise error
    }
  }
  {
    host: fields[0].trim(chars="[]").to_lower().to_owned(),
    port: port(fields[1]),
    target,
    target_port: if resolve {
      None
    } else {
      port(fields[3])
    },
    resolve,
  }
}

///|
fn dial_target(
  url : ParsedUrl,
  destinations : Array[Destination],
) -> @netops.DialTarget? raise TransferError {
  if destinations.is_empty() {
    return None
  }
  let host = url.socket_host()
  let port = url.socket_port().to_uint16()
  let mut selected = None
  for entry in destinations {
    if (entry.host == "" || entry.host == "*" || entry.host == host.to_lower()) &&
      (entry.port is None || entry.port == Some(port)) {
      selected = Some(@netops.DialTarget::{
        host: if entry.target == "" {
          host
        } else {
          entry.target
        },
        port: entry.target_port.unwrap_or(port),
      })
      if !entry.resolve {
        break
      }
    }
  }
  selected
}
