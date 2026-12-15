///|
pub(all) enum RuleFile {
  Ignore
  Info
}

///|
priv enum Rule {
  Filter(Pattern, by_name~ : Bool, keep~ : Bool)
  Describe(String, Array[(Pattern, Pattern)], Array[String])
}

///|
/// Each directory extends its own branch, sharing ancestor rules with siblings.
pub struct Rules {
  priv ignore_case : Bool
  priv files : @list.List[Array[Rule]]
}

///|
pub fn Rules::new(ignore_case~ : Bool = false) -> Rules {
  { ignore_case, files: @list.List([]), }
}

///|
fn rule_text(line : StringView) -> String {
  let mut end = line.length()
  while end > 0 && line[end - 1] == ' ' && (end == 1 || line[end - 2] != '\\') {
    end -= 1
  }
  let value = line[:end]
  if !value.contains("\\") {
    return value.to_owned()
  }
  let out = StringBuilder()
  let mut escaped = false
  for c in value {
    if c == '\\' && !escaped {
      escaped = true
    } else {
      out.write_char(c)
      escaped = false
    }
  }
  out.to_string()
}

///|
pub fn Rules::with_file(
  self : Rules,
  kind : RuleFile,
  base : String,
  text : String,
) -> Rules {
  let rules : Array[Rule] = []
  let mut patterns = []
  let mut messages = []
  fn finish() -> Unit {
    if !patterns.is_empty() {
      rules.push(Describe(base, patterns, messages))
    }
    patterns = []
    messages = []
  }
  for raw in text.split("\n") {
    if raw.has_prefix("#") {
      continue
    }
    let line = rule_text(raw)
    if line.is_empty() {
      continue
    }
    match kind {
      Ignore => {
        let keep = raw.has_prefix("!")
        let body = if keep { line[1:] } else { line[:] }
        let pattern = body.strip_prefix("/").unwrap_or(body).to_owned()
        let by_name = match body.find("/") {
          None => true
          Some(i) => i + 1 == body.length()
        }
        let compiled = compile_pattern(
          if by_name {
            pattern
          } else {
            base + "/" + pattern
          },
          self.ignore_case,
        )
        rules.push(Filter(compiled, by_name~, keep~))
      }
      Info => {
        if line.has_prefix("\t") {
          messages.push(line[1:].to_owned())
          continue
        }
        if !messages.is_empty() {
          finish()
        }
        let pattern = line.strip_prefix("/").unwrap_or(line[:]).to_owned()
        patterns.push(
          (
            compile_pattern(pattern, self.ignore_case),
            compile_pattern(base + "/" + pattern, self.ignore_case),
          ),
        )
      }
    }
  }
  finish()
  if rules.is_empty() {
    self
  } else {
    { ..self, files: @list.cons(rules, self.files), }
  }
}

///|
/// A negation in any active file rescues an ignored entry. Descriptions
/// instead use the first matching group in the closest file.
pub fn Rules::select(
  self : Rules,
  path : String,
  name : String,
  directory : Bool,
  parent~ : String = "",
) -> (Bool, Array[String]?) {
  guard !self.files.is_empty() else { return (true, None) }
  let full = match_bytes(path, self.ignore_case)
  let leaf = match_bytes(name, self.ignore_case)
  let mut hide = false
  let mut keep = false
  let mut info = None
  for rules in self.files {
    for rule in rules {
      // Rule files only accept positive matches, unlike -P and -I.
      match rule {
        Filter(pattern, by_name~, keep=restore) if !keep && (restore || !hide) =>
          if pattern.result(if by_name { leaf } else { full }, directory) == 1 {
            if restore {
              keep = true
            } else {
              hide = true
            }
          }
        Describe(base, patterns, lines) if info is None =>
          if patterns.any(pair => {
              let (direct, anchored) = pair
              direct.result(full, directory) == 1 ||
              (base == parent && direct.result(leaf, directory) == 1) ||
              anchored.result(full, directory) == 1
            }) {
            info = Some(lines)
          }
        _ => ()
      }
    }
  }
  (!hide || keep, info)
}
