///|
pub(all) enum Field {
  Filename
  Number
  Offset
  Separator
  SelectedMatch
  ContextMatch
  SelectedLine
  ContextLine
}

///|
pub struct Palette {
  priv starts : Array[Bytes]
  priv reset : Bytes
  reverse : Bool
}

///|
fn Field::index(self : Field) -> Int32 {
  match self {
    Filename => 0
    Number => 1
    Offset => 2
    Separator => 3
    SelectedMatch => 4
    ContextMatch => 5
    SelectedLine => 6
    ContextLine => 7
  }
}

///|
fn sgr(value : StringView) -> Bool {
  value.iter().all(c => c is (';' | '0'..<='9'))
}

///|
/// The optional warning is emitted only if a match style still comes from GREP_COLOR.
pub fn Palette::parse(settings : String, legacy : String) -> (Palette, String?) {
  let codes = ["35", "32", "32", "36", "01;31", "01;31", "", ""]
  let mut legacy_selected = !legacy.is_empty() && sgr(legacy[:])
  let mut legacy_context = legacy_selected
  if legacy_selected {
    codes[SelectedMatch.index()] = legacy
    codes[ContextMatch.index()] = legacy
  }
  let mut erase = true
  let mut reverse = false
  for setting in settings.split(":") {
    let equals = setting.find("=")
    let key = setting[:equals.unwrap_or(setting.length())]
    let value = equals.map(i => setting[i + 1:])
    if value is Some(v) && (key.is_empty() || !sgr(v)) {
      break
    }
    match key {
      "ne" => erase = false
      "rv" => reverse = true
      "mt" => {
        if value is Some(v) {
          codes[SelectedMatch.index()] = v.to_owned()
          legacy_selected = false
        }
        codes[ContextMatch.index()] = codes[SelectedMatch.index()]
        legacy_context = legacy_selected
      }
      _ => {
        guard value is Some(v) else { continue }
        let field : Field = match key {
          "ms" => {
            legacy_selected = false
            SelectedMatch
          }
          "mc" => {
            legacy_context = false
            ContextMatch
          }
          "sl" => SelectedLine
          "cx" => ContextLine
          "fn" => Filename
          "ln" => Number
          "bn" => Offset
          "se" => Separator
          _ => continue
        }
        codes[field.index()] = v.to_owned()
      }
    }
  }
  let suffix = if erase { "m\u001b[K" } else { "m" }
  let starts = codes.map(code => {
    if code.is_empty() {
      b""
    } else {
      @utf8.encode("\u001b[" + code + suffix)
    }
  })
  let warning = if legacy_selected || legacy_context {
    Some(
      "grep: warning: GREP_COLOR='" +
      legacy +
      "' is deprecated; use GREP_COLORS='mt=" +
      legacy +
      "'\n",
    )
  } else {
    None
  }
  ({ starts, reset: @utf8.encode("\u001b[" + suffix), reverse, }, warning)
}

///|
pub fn Palette::enabled(self : Palette, field : Field) -> Bool {
  !self.starts[field.index()].is_empty()
}

///|
pub fn Palette::opening(self : Palette, field : Field) -> Bytes {
  self.starts[field.index()]
}

///|
pub fn Palette::closing(self : Palette, field : Field) -> Bytes {
  if self.enabled(field) {
    self.reset
  } else {
    b""
  }
}

///|
pub fn Palette::write(
  self : Palette,
  buffer : @buffer.Buffer,
  field : Field,
  data : BytesView,
) -> Unit {
  buffer.write_bytesview(self.opening(field))
  buffer.write_bytesview(data)
  buffer.write_bytesview(self.closing(field))
}
