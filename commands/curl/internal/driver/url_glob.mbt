///|
const MAX_EXPANSIONS = 10000

///|
fn url_range(text : StringView) -> Array[String] raise UsageError {
  let error = UsageError("bad range in URL")
  let (range, step) = match text.split_once(":") {
    Some((range, value)) =>
      (range, @string.parse_int(value) catch { _ => raise error })
    None => (text, 1)
  }
  guard step > 0 && range.split_once("-") is Some((lo, hi)) else { raise error }
  let letters = lo.length() == 1 &&
    hi.length() == 1 &&
    (
      (lo[0] is ('a'..<='z') && hi[0] is ('a'..<='z')) ||
      (lo[0] is ('A'..<='Z') && hi[0] is ('A'..<='Z'))
    )
  let (first, last) = if letters {
    (lo[0].to_int(), hi[0].to_int())
  } else {
    (
      @string.parse_int(lo) catch {
        _ => raise error
      },
      @string.parse_int(hi) catch {
        _ => raise error
      },
    )
  }
  guard first >= 0 && last >= first && (last - first) / step < MAX_EXPANSIONS else {
    raise error
  }
  Array::makei((last - first) / step + 1, i => {
    let n = first + i * step
    if letters {
      n.to_char().unwrap().to_string()
    } else {
      let digits = n.to_string()
      if lo.has_prefix("0") && lo.length() > digits.length() {
        "0".repeat(lo.length() - digits.length()) + digits
      } else {
        digits
      }
    }
  })
}

///|
fn expand_urls(
  url : String,
  disabled : Bool,
) -> Array[(String, Array[String])] raise UsageError {
  if disabled || (!url.contains("{") && !url.contains("[")) {
    return [(url, [])]
  }
  let mut result : Array[(String, Array[String])] = [("", [])]
  let mut begin = 0
  let mut i = 0
  while i < url.length() {
    let brace = url[i] == '{'
    if !brace && url[i] != '[' {
      i += 1
      continue
    }
    let close = if brace { "}" } else { "]" }
    guard url[i + 1:].find(close) is Some(length) else {
      raise UsageError("unmatched brace or bracket in URL")
    }
    let end = i + 1 + length
    let pattern = url[i + 1:end]
    if !brace && pattern.contains(":") && !pattern.contains("-") {
      i = end + 1
      continue
    }
    let values = if brace {
      pattern.split(",").map(item => item.to_owned()).to_array()
    } else {
      url_range(pattern)
    }
    if values.is_empty() || result.length() > MAX_EXPANSIONS / values.length() {
      raise UsageError("too many URL expansions")
    }
    let next = []
    let literal = url[begin:i].to_owned()
    for (prefix, groups) in result {
      for value in values {
        next.push((prefix + literal + value, [..groups, value]))
      }
    }
    result = next
    i = end + 1
    begin = i
  }
  result.map(pair => (pair.0 + url[begin:].to_owned(), pair.1))
}

///|
fn default_protocol(url : String, fallback : String?) -> String {
  if url.contains("://") || url.to_lower().has_prefix("file:") {
    return url
  }
  if url.split_once(":") is Some((_, after)) &&
    !url.has_prefix("[") &&
    (after.is_empty() || !(after[0] is ('0'..<='9'))) {
    return url
  }
  fallback.unwrap_or("http") + "://" + url
}
