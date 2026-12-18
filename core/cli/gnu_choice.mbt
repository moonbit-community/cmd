///|
/// Match an exact name or a unique abbreviation. Aliases in one group have
/// the same meaning. Return the first name in the selected group.
pub fn gnu_choice(
  option : String,
  value : String,
  groups : ArrayView[Array[String]],
) -> String raise CliError {
  for group in groups {
    if group.contains(value) {
      return group[0]
    }
  }
  let matches = groups
    .iter()
    .filter(group => group.any(name => name.has_prefix(value)))
  let reason = match matches.next() {
    None => "invalid"
    Some(group) if matches.next() is None => return group[0]
    Some(_) => "ambiguous"
  }
  let message = StringBuilder()
  message.write_string(reason)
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
