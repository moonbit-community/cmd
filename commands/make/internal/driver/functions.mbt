///|
fn function_arity(name : String) -> (Int32, Int32)? {
  match name {
    "abspath"
    | "basename"
    | "dir"
    | "notdir"
    | "suffix"
    | "firstword"
    | "lastword"
    | "sort"
    | "strip"
    | "words"
    | "realpath"
    | "origin"
    | "flavor"
    | "value" => Some((0, 1))
    "filter"
    | "filter-out"
    | "findstring"
    | "join"
    | "word"
    | "addprefix"
    | "addsuffix" => Some((2, 2))
    "patsubst" | "subst" | "wordlist" | "foreach" => Some((3, 3))
    "if" => Some((2, 3))
    "and" | "or" => Some((0, 0))
    _ => None
  }
}

///|
fn function_arguments(
  raw : String,
  open : Char,
  close : Char,
  limit : Int32,
) -> Array[String] {
  let arguments = []
  let mut start = 0
  let mut nesting = 0
  for index in 0..<raw.length() {
    let ch = raw[index].to_int()
    if ch == open.to_int() {
      nesting += 1
    } else if ch == close.to_int() {
      nesting -= 1
    } else if ch == 44 &&
      nesting == 0 &&
      (limit == 0 || arguments.length() + 1 < limit) {
      arguments.push(raw[start:index].to_owned())
      start = index + 1
    }
  }
  arguments.push(raw[start:].to_owned())
  arguments
}

///|
fn word_ranges(text : String) -> Array[(Int32, Int32)] {
  let ranges = []
  let mut index = 0
  while index < text.length() {
    if text[index] is (' ' | '\t' | '\r' | '\n' | '\u000b' | '\u000c') {
      index += 1
      continue
    }
    let start = index
    while index < text.length() &&
          !(text[index] is (' ' | '\t' | '\r' | '\n' | '\u000b' | '\u000c')) {
      index += 1
    }
    ranges.push((start, index))
  }
  ranges
}

///|
fn function_words(text : String) -> Array[String] {
  word_ranges(text).map(range => text[range.0:range.1].to_owned())
}

///|
priv struct PercentPattern {
  prefix : String
  suffix : String?
}

///|
fn PercentPattern::parse(text : String) -> PercentPattern {
  let prefix = StringBuilder()
  let mut slashes = 0
  for index in 0..<text.length() {
    let ch = text[index]
    if ch == '\\' {
      slashes += 1
      continue
    }
    if ch == '%' {
      for _ in 0..<(slashes / 2) {
        prefix.write_char('\\')
      }
      if slashes % 2 == 0 {
        return {
          prefix: prefix.to_string(),
          suffix: Some(text[index + 1:].to_owned()),
        }
      }
      prefix.write_char('%')
    } else {
      for _ in 0..<slashes {
        prefix.write_char('\\')
      }
      // Write the original UTF-16 slice intact, including surrogate pairs.
      prefix.write_stringview(text[index:index + 1])
    }
    slashes = 0
  }
  for _ in 0..<slashes {
    prefix.write_char('\\')
  }
  { prefix: prefix.to_string(), suffix: None, }
}

///|
fn PercentPattern::stem(self : PercentPattern, word : String) -> String? {
  match self.suffix {
    None => if self.prefix == word { Some("") } else { None }
    Some(suffix) if word.length() >= self.prefix.length() + suffix.length() &&
      word.has_prefix(self.prefix) &&
      word.has_suffix(suffix) =>
      Some(
        word[self.prefix.length():word.length() - suffix.length()].to_owned(),
      )
    _ => None
  }
}

///|
fn replace_words(
  pattern : PercentPattern,
  replacement : String,
  text : String,
) -> String {
  if pattern.suffix is None {
    let out = StringBuilder()
    let mut last = 0
    for (begin, end) in word_ranges(text) {
      if text[begin:end] == pattern.prefix[:] {
        out.write_stringview(text[last:begin])
        out.write_string(replacement)
        last = end
      }
    }
    out.write_stringview(text[last:])
    return out.to_string()
  }
  let template = PercentPattern::parse(replacement)
  let result = []
  for word in function_words(text) {
    let value = match pattern.stem(word) {
      None => word
      Some(stem) =>
        match template.suffix {
          None => template.prefix
          Some(suffix) => template.prefix + stem + suffix
        }
    }
    if value != "" {
      result.push(value)
    }
  }
  result.join(" ")
}

///|
fn word_index(text : String, zero~ : Bool) -> Int32 raise MakeError {
  let value = @string.parse_int(text.trim(), radix=10) catch {
    _ => raise MakeError("non-numeric word index '\{text}'")
  }
  guard value > 0 || (zero && value == 0) else {
    raise MakeError("invalid word index '\{text}'")
  }
  value
}

///|
async fn evaluate_function(
  name : String,
  args : Array[String],
  variables : Map[String, Variable],
  automatic : Map[String, String],
  cwd : String,
  evaluate : async (String, Map[String, String]) -> String,
) -> String {
  match name {
    "if" => {
      let condition = evaluate(
        args[0].trim(chars=" \t\r\n\u000b\u000c").to_owned(),
        automatic,
      )
      if condition == "" && args.length() == 2 {
        return ""
      }
      return evaluate(args[if condition != "" { 1 } else { 2 }], automatic)
    }
    "and" | "or" => {
      let mut value = ""
      for arg in args {
        value = evaluate(arg, automatic)
        if (name == "or") == (value != "") {
          break
        }
      }
      return value
    }
    "foreach" => {
      let variable = evaluate(args[0], automatic)
      let list = function_words(evaluate(args[1], automatic))
      let scope = automatic.copy()
      let out = []
      for item in list {
        scope[variable] = item
        out.push(evaluate(args[2], scope))
      }
      return out.join(" ")
    }
    _ => ()
  }
  let values = []
  for arg in args {
    values.push(evaluate(arg, automatic))
  }
  let first = values[0]
  match name {
    "value" =>
      automatic
      .get(first)
      .unwrap_or_else(() => variables.get(first).map(v => v.value).unwrap_or(""))
    "origin" =>
      if automatic.contains(first) {
        "automatic"
      } else {
        match variables.get(first) {
          None => "undefined"
          Some(v) =>
            match v.origin {
              Default => "default"
              CommandLine => "command line"
              File | Definition(_, _) => "file"
              Override(_, _) => "override"
              Environment => "environment"
              EnvironmentOverride => "environment override"
            }
        }
      }
    "flavor" =>
      if automatic.contains(first) {
        "simple"
      } else {
        match variables.get(first) {
          Some(v) => if v.immediate { "simple" } else { "recursive" }
          None => "undefined"
        }
      }
    "subst" =>
      if first == "" {
        values[2] + values[1]
      } else {
        values[2].replace_all(old=first, new=values[1])
      }
    "patsubst" =>
      replace_words(PercentPattern::parse(first), values[1], values[2])
    "findstring" => if values[1].contains(first) { first } else { "" }
    "filter" | "filter-out" => {
      let patterns = function_words(first).map(PercentPattern::parse)
      function_words(values[1])
      .filter(word => {
        patterns.any(p => p.stem(word) is Some(_)) == (name == "filter")
      })
      .join(" ")
    }
    "addprefix" | "addsuffix" =>
      function_words(values[1])
      .map(word => if name == "addprefix" { first + word } else { word + first })
      .join(" ")
    "join" => {
      let left = function_words(first)
      let right = function_words(values[1])
      Array::makei(left.length().max(right.length()), i => {
        left.get(i).unwrap_or("") + right.get(i).unwrap_or("")
      }).join(" ")
    }
    "word" => {
      let index = word_index(first, zero=false)
      function_words(values[1]).get(index - 1).unwrap_or("")
    }
    "wordlist" => {
      let start = word_index(first, zero=false) - 1
      let stop = word_index(values[1], zero=true)
      let text = values[2]
      let spans = word_ranges(text)
      let end = stop.min(spans.length())
      if start >= end {
        ""
      } else {
        text[spans[start].0:spans[end - 1].1].to_owned()
      }
    }
    "words" => word_ranges(first).length().to_string()
    "strip" => function_words(first).join(" ")
    "firstword" => function_words(first).get(0).unwrap_or("")
    "lastword" => function_words(first).last().unwrap_or("")
    "sort" => {
      let words = distinct_words(function_words(first))
      words.sort_by((a, b) => a.lexical_compare(b))
      words.join(" ")
    }
    "abspath" | "realpath" => {
      let paths = []
      for word in function_words(first) {
        let path = path_in(cwd, word)
        if name == "realpath" {
          let resolved = @fs.realpath(path) catch { _ => continue }
          paths.push(resolved)
        } else {
          paths.push(@path.Path(path).normalize().to_string())
        }
      }
      paths.join(" ")
    }
    "dir" | "notdir" | "basename" | "suffix" => {
      let paths = []
      for word in function_words(first) {
        let slash = word.rev_find("/").unwrap_or(-1)
        if name == "dir" {
          paths.push(if slash < 0 { "./" } else { word[:slash + 1].to_owned() })
        } else if name == "notdir" {
          paths.push(word[slash + 1:].to_owned())
        } else {
          let dot = word.rev_find(".").unwrap_or(-1)
          if name == "basename" {
            paths.push(if dot > slash { word[:dot].to_owned() } else { word })
          } else if dot > slash {
            paths.push(word[dot:].to_owned())
          }
        }
      }
      paths.join(" ")
    }
    _ => abort("unexpected make function")
  }
}
