///|
pub fn split_rule_separator(
  text : String,
  separator : Char,
) -> (String, String)? {
  let closes : Array[Char] = []
  let mut offset = 0
  let mut skip = false
  for ch in text {
    let start = offset
    offset += ch.utf16_len()
    if skip {
      skip = false
      continue
    }
    if ch == '\\' {
      skip = true
    } else if ch == '#' && closes.is_empty() {
      return None
    } else if ch == '$' && text.get_char(offset) is Some('(' | '{' as open) {
      closes.push(if open == '(' { ')' } else { '}' })
      skip = true
    } else if closes.last() == Some(')') && ch == '(' {
      closes.push(')')
    } else if closes.last() == Some('}') && ch == '{' {
      closes.push('}')
    } else if closes.last() == Some(ch) {
      ignore(closes.pop())
    } else if ch == separator && closes.is_empty() {
      return Some((text[:start].to_owned(), text[offset:].to_owned()))
    }
  }
  None
}

///|
pub fn split_inline_recipe(text : String) -> (String, String?) {
  match split_rule_separator(text, ';') {
    Some((rule, recipe)) => (rule, Some(recipe))
    None => (text, None)
  }
}
