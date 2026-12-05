///|
pub fn shell_word(value : String) -> String {
  @utf8.decode_lossy(Style::Shell.quote(@utf8.encode(value)), ignore_bom=false)
}

///|
pub fn c_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
) -> String {
  let bytes = @utf8.encode(value)
  if !bytes.is_empty() {
    for i = 0; i < bytes.length(); {
      let (printable, length) = printable_unit(profile, bytes, i)
      if !printable || bytes[i] is (b' ' | b'\\' | b'"') {
        break
      }
      continue i + length
    } nobreak {
      return value
    }
  }
  @utf8.decode_lossy(Style::CQuote.quote(bytes, profile~), ignore_bom=false)
}

///|
pub fn shell_name(
  value : String,
  profile~ : @textwidth.Profile = @textwidth.current(),
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  let style : Style = if force { ShellEscapeAlways } else { ShellEscape }
  let extra = if colon { Set([b':']) } else { Set([]) }
  @utf8.decode_lossy(
    style.quote(@utf8.encode(value), profile~, extra~),
    ignore_bom=false,
  )
}

///|
/// GNU C-profile shell-escape quoting of arbitrary bytes.
pub fn shell_escape(
  bytes : BytesView,
  force~ : Bool = false,
  colon~ : Bool = false,
) -> String {
  let extra = if colon { Set([b':']) } else { Set([]) }
  @utf8.decode_lossy(
    shell_bytes(bytes, CBytes, extra, always=force, escape=true, pad_null=true),
    ignore_bom=false,
  )
}
