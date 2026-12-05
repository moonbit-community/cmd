///|
/// GNU locale quoting under the fixed C byte profile.
pub fn locale_quote(bytes : BytesView) -> String {
  @utf8.decode_lossy(
    Style::Locale.quote(bytes, profile=CBytes),
    ignore_bom=false,
  )
}

///|
pub fn locale_word(raw : String) -> String {
  @utf8.decode_lossy(Style::Locale.quote(@utf8.encode(raw)), ignore_bom=false)
}
