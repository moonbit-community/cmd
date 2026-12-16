///|
fn unsafe_request_character(character : Char) -> Bool {
  character <= ' ' || character == '\u007f'
}

///|
fn decode_host(value : String) -> String raise TransferError {
  let input = @utf8.encode(value)
  let output = Buffer()
  let mut index = 0
  while index < input.length() {
    if input[index] == b'%' &&
      index + 2 < input.length() &&
      @netops.hex_value(input[index + 1].to_char()) is Some(high) &&
      @netops.hex_value(input[index + 2].to_char()) is Some(low) {
      let byte = ((high << 4) | low).to_byte()
      if byte == b'\x00' {
        output.write_bytesview(b"%00")
      } else {
        guard byte >= b' ' && byte != b'\x7f' else {
          raise invalid_url("URL host contains an escaped control character")
        }
        output.write_byte(byte)
      }
      index += 3
    } else {
      output.write_byte(input[index])
      index += 1
    }
  }
  @utf8.decode(output.to_bytes()) catch {
    _ => raise invalid_url("URL host is not valid UTF-8")
  }
}

///|
pub fn proxy_bypassed(
  url : String,
  no_proxy : String?,
  utf8_hosts~ : Bool = true,
) -> Bool {
  guard no_proxy is Some(list) else { return false }
  let host = @netops.parse_absolute_url(url)
    .for_transfer(utf8_hosts~)
    .socket_host() catch {
      _ => return false
    }
  @netops.matches_no_proxy(host, list)
}

///|
fn ParsedUrl::transfer_host(
  self : ParsedUrl,
  utf8_hosts : Bool,
) -> String raise TransferError {
  if self.host_normalized || self.ip_literal {
    return self.host
  }
  let decoded = decode_host(self.host)
  if decoded.iter().all(character => character.to_int() < 128) {
    return cookie_ascii_lower(decoded)
  }
  if !utf8_hosts {
    if !self.host.iter().all(character => character.to_int() < 128) {
      return cookie_ascii_lower(decoded)
    }
  }
  @netops.idna_host(decoded) catch {
    _ => decoded
  }
}

///|
fn request_component(value : String, decode_iri : Bool) -> String {
  let input = @utf8.encode(value)
  let result = Buffer()
  let hex = b"0123456789ABCDEF"
  let mut i = 0
  while i < input.length() {
    let b = input[i]
    i += 1
    if b == b'%' &&
      i + 1 < input.length() &&
      @netops.hex_value(input[i].to_char()) is Some(high) &&
      @netops.hex_value(input[i + 1].to_char()) is Some(low) {
      let decoded = ((high << 4) | low).to_byte()
      // IRI conversion leaves reserved separators and unsafe bytes escaped.
      if decode_iri &&
        decoded
        is (b'a'..<=b'z'
        | b'A'..<=b'Z'
        | b'0'..<=b'9'
        | b'!'
        | b'\''
        | b'('
        | b')'
        | b'*'
        | b'-'
        | b'.'
        | b'_'
        | b'~') {
        result.write_byte(decoded)
      } else {
        result.write_bytesview(input[i - 1:i + 2])
      }
      i += 2
    } else if b <= 32 ||
      b >= 127 ||
      b
      is (b'%'
      | b'"'
      | b'<'
      | b'>'
      | b'\\'
      | b'^'
      | b'\x60'
      | b'{'
      | b'|'
      | b'}') {
      result.write_byte(b'%')
      result.write_byte(hex[b.to_int() >> 4])
      result.write_byte(hex[b.to_int() & 15])
    } else {
      result.write_byte(b)
    }
  }
  @utf8.decode_lossy(result.to_bytes())
}

///|
fn ParsedUrl::request_host(self : ParsedUrl) -> String {
  let host = if self.host.contains(":") && !self.ip_literal {
    "[" + self.host + "]"
  } else {
    self.host
  }
  match self.port {
    Some(port) if port != (if self.scheme == "https" { 443 } else { 80 }) =>
      host + ":" + port.to_string()
    _ => host
  }
}

///|
fn ParsedUrl::for_transfer(
  self : ParsedUrl,
  utf8_hosts~ : Bool = true,
  decode_iri~ : Bool = false,
) -> ParsedUrl raise TransferError {
  if self.user_info is Some(info) && (info.is_empty() || info.has_prefix(":")) {
    raise invalid_url("URL username is empty")
  }
  if !self.host_normalized {
    for character in self.endpoint {
      guard !unsafe_request_character(character) else {
        raise invalid_url(
          "URL host contains an unescaped space or control character",
        )
      }
    }
  }
  let host = self.transfer_host(utf8_hosts)
  let endpoint = host + self.endpoint[self.host.length():].to_owned()
  let authority = match self.user_info {
    Some(user_info) => user_info + "@" + endpoint
    None => endpoint
  }
  {
    scheme: self.scheme,
    authority,
    endpoint,
    user_info: self.user_info,
    host,
    host_normalized: true,
    ip_literal: self.ip_literal,
    port: self.port,
    path: request_component(self.path, decode_iri),
    query: match self.query {
      Some(query) => Some(request_component(query, decode_iri))
      None => None
    },
  }
}
