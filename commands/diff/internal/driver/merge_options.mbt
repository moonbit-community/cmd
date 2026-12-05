///|
fn merge_option(name : StringView) -> Bool {
  name
  is ("ifdef"
  | "line-format"
  | "unchanged-line-format"
  | "old-line-format"
  | "new-line-format"
  | "unchanged-group-format"
  | "old-group-format"
  | "new-group-format"
  | "changed-group-format")
}

///|
fn set_format(
  values : Map[String, String],
  name : String,
  value : String,
) -> Unit raise DiffError {
  let option = if name == "ifdef" { "-D" } else { "--" + name }
  fn set(key : String, format : String) -> Unit raise DiffError {
    if values.get(key) is Some(old) && old != format {
      raise usage_error(
        "conflicting " +
        option +
        " option value " +
        @quoting.locale_word(format),
      )
    }
    values[key] = format
  }
  match name {
    "line-format" =>
      for key in ["unchanged-line-format", "old-line-format", "new-line-format"] {
        set(key, value)
      }
    "ifdef" => {
      let unless = "#ifndef " + value + "\n%<"
      let end = "#endif /* " + value + " */\n"
      set("unchanged-group-format", "%=")
      set("old-group-format", unless + "#endif /* ! " + value + " */\n")
      set("new-group-format", "#ifdef " + value + "\n%>" + end)
      set(
        "changed-group-format",
        unless + "#else /* " + value + " */\n%>" + end,
      )
    }
    _ => set(name, value)
  }
}
