///|
fn time_kind(arg : String?) -> @fsops.TimestampKind raise {
  guard arg is Some(name) else { return ModificationTime }
  if !name.is_empty() {
    if ["atime", "access", "use"].any(s => s.has_prefix(name)) {
      return AccessTime
    }
    if ["ctime", "status"].any(s => s.has_prefix(name)) {
      return StatusChangeTime
    }
  }
  raise Failure(
    "invalid argument '\{name}' for '--time'\nValid arguments are:\n  - 'atime', 'access', 'use'\n  - 'ctime', 'status'\nTry 'du --help' for more information.",
  )
}

///|
fn time_format(argument : String?) -> String raise {
  let style = match argument {
    Some(value) => value
    None => {
      let mut value = @env.get_env_var("TIME_STYLE").unwrap_or("long-iso")
      if value == "locale" {
        value = "long-iso"
      }
      if value.has_prefix("+") {
        value = value.before("\n").unwrap_or(value[:]).to_owned()
      } else {
        while value.has_prefix("posix-") {
          value = value[6:].to_owned()
        }
      }
      value
    }
  }
  if style.has_prefix("+") {
    return style[1:].to_owned()
  }
  if !style.is_empty() {
    if "iso".has_prefix(style) {
      return "%Y-%m-%d"
    }
    if "long-iso".has_prefix(style) {
      return "%Y-%m-%d %H:%M"
    }
    if "full-iso".has_prefix(style) {
      return "%Y-%m-%d %H:%M:%S.%N %z"
    }
  }
  raise Failure("invalid argument '\{style}' for 'time style'")
}
