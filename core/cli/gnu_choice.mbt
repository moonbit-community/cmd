///|
/// Match an exact name or a unique abbreviation. Aliases in one group have
/// the same meaning. Return the first name in the selected group.
pub fn gnu_choice(
  option : String,
  value : String,
  groups : ArrayView[Array[String]],
) -> String raise CliError {
  let mut selected = None
  let mut ambiguous = false
  for group in groups {
    if group.contains(value) {
      return group[0]
    }
    if group.any(name => name.has_prefix(value)) {
      ambiguous = selected is Some(_)
      selected = Some(group[0])
    }
  }
  if !ambiguous && selected is Some(name) {
    return name
  }
  let message = StringBuilder()
  message.write_string(if ambiguous { "ambiguous" } else { "invalid" })
  message.write_string(
    " argument " +
    @quoting.locale_word(value) +
    " for " +
    @quoting.locale_word(option),
  )
  message.write_string("\nValid arguments are:")
  for group in groups {
    message.write_string("\n  - " + group.map(@quoting.locale_word).join(", "))
  }
  raise CliError(kind=InvalidValue, option~, message=message.to_string())
}
