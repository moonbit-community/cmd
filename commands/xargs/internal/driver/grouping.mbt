///|
priv enum Grouping {
  Unlimited
  Arguments(Int32)
  Lines(Int32)
  Substitute(String)
}

///|
fn grouping_option(arg : String) -> (Char, String?)? {
  if arg.has_prefix("--") {
    let end = arg.find("=").unwrap_or(arg.length())
    let code = match arg[:end] {
      "--replace" => 'i'
      "--max-lines" => 'l'
      "--max-args" => 'n'
      _ => return None
    }
    return Some(
      (
        code,
        if end < arg.length() {
          Some(arg[end + 1:].to_owned())
        } else {
          None
        },
      ),
    )
  }
  if arg.length() >= 2 &&
    arg[0] == '-' &&
    arg[1] is ('n' | 'L' | 'l' | 'I' | 'i') {
    let code = arg[1].to_int().unsafe_to_char()
    Some(
      (code, if arg.length() == 2 { None } else { Some(arg[2:].to_owned()) }),
    )
  } else {
    None
  }
}

///|
async fn Grouping::change(
  self : Grouping,
  next : Grouping,
  flag : Char,
) -> Grouping {
  let previous = match (self, next) {
    (Substitute(_), Arguments(1)) => return self
    (Unlimited, _)
    | (Arguments(_), Arguments(_))
    | (Lines(_), Lines(_))
    | (Substitute(_), Substitute(_)) => return next
    (Arguments(_), _) => "--max-args"
    (Lines(_), _) => "--max-lines"
    (Substitute(_), _) => "--replace"
  }
  let option = match flag {
    'n' => "--max-args/-n"
    'L' => "-L"
    'l' => "--max-lines/-l"
    _ => "--replace/-I/-i"
  }
  @stdio.stderr.text.write(
    "xargs: warning: options \{previous} and \{option} are mutually exclusive, ignoring previous \{previous} value\n",
  )
  next
}
