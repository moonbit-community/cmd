///|
fn cookie_suffix_contains(rules : FixedArray[String], value : String) -> Bool {
  rules.binary_search_by(rule => rule.lexical_compare(value)) is Ok(_)
}

///|
pub fn cookie_public_suffix(domain : String) -> Bool {
  // libpsl's cookie policy includes both sections and wildcard bases. Its
  // prevailing '*' also treats unknown single-label domains as suffixes.
  let domain = if domain.has_prefix(".") {
    domain[1:].to_owned()
  } else {
    domain
  }
  let labels = domain.split(".").count()
  if labels > 255 {
    return false
  }
  if labels == 1 {
    return true
  }
  if cookie_suffix_contains(cookie_suffix_exception, domain) {
    return false
  }
  if cookie_suffix_contains(cookie_suffix_exact, domain) {
    return true
  }
  match domain.find(".") {
    Some(dot) =>
      cookie_suffix_contains(
        cookie_suffix_wildcard,
        domain[dot + 1:].to_owned(),
      )
    None => false
  }
}

///|
pub fn cookie_longest_suffix(host : String) -> String {
  // Match libpsl 0.21.2's bounded rightmost-nine-label search. Checking the
  // host from left to right is essential for non-contiguous listed suffixes
  // such as forgot.his.name and name, where his.name itself is not listed.
  let mut domain = for labels = 0, end = host.length() {
    if labels == 9 {
      break host[end + 1:].to_owned()
    }
    guard host[:end].rev_find(".") is Some(dot) else { break host }
    continue labels + 1, dot
  }
  while !cookie_public_suffix(domain) {
    match domain.find(".") {
      Some(dot) => domain = domain[dot + 1:].to_owned()
      None => break
    }
  }
  domain
}

///|
fn cookie_ipv4_spelling(domain : StringView) -> Bool {
  let mut count = 0
  for part in domain.split(".") {
    if count == 4 ||
      part.is_empty() ||
      (part.length() > 1 && part.has_prefix("0")) ||
      !part.iter().all(c => c >= '0' && c <= '9') {
      return false
    }
    count += 1
  }
  count == 4
}

///|
pub fn cookie_ip_literal(domain : String) -> Bool {
  if domain.contains("%") || domain.has_prefix("[") || domain.has_suffix("]") {
    return false
  }
  let address = if domain.contains(":") {
    if !domain
      .iter()
      .all(c => c is ('0'..<='9' | 'a'..<='f' | 'A'..<='F' | ':' | '.')) {
      return false
    }
    if domain.contains(".") &&
      !cookie_ipv4_spelling(domain[domain.rev_find(":").unwrap() + 1:]) {
      return false
    }
    "[" + domain + "]:0"
  } else {
    if !cookie_ipv4_spelling(domain) {
      return false
    }
    domain + ":0"
  }
  ignore(@socket.Addr::parse(address)) catch {
    _ => return false
  }
  true
}
