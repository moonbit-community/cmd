///|
fn uri_component(text : String, path~ : Bool) -> String {
  let out = StringBuilder()
  let hex = "0123456789abcdef"
  for byte in @utf8.encode(text) {
    let c = byte.to_int().unsafe_to_char()
    if c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '~' | '-' | '.' | '_') ||
      (path && c == '/') {
      out.write_char(c)
    } else {
      let n = byte.to_int()
      out.write_char('%')
      out.write_char(hex[n / 16].to_int().unsafe_to_char())
      out.write_char(hex[n % 16].to_int().unsafe_to_char())
    }
  }
  out.to_string()
}

///|
async fn hyperlink(path : String, host : String) -> String {
  let absolute = @pathresolve.resolve_path(path, Missing, false) catch {
    @pathresolve.ReadlinkBoundary(_) =>
      raise @fsops.FsOpError(
        "unsupported capability: unresolved symbolic-link target (readlink)",
      )
    error =>
      raise @fsops.FsOpError(
        "error canonicalizing " +
        @quoting.shell_name(path, force=true) +
        ": " +
        @pathresolve.error_text(error),
      )
  }
  let url_path = if @platform.is_windows() {
    absolute.replace_all(old="\\", new="/")
  } else {
    absolute
  }
  "\u001b]8;;file://" +
  host +
  (if url_path.has_prefix("/") { "" } else { "/" }) +
  uri_component(url_path, path=true) +
  "\u001b\\"
}

///|
fn linked_text(
  text : String,
  open : String,
  outer_quotes~ : Bool = false,
) -> String {
  let close = "\u001b]8;;\u001b\\"
  if outer_quotes {
    text[:1].to_owned() +
    open +
    text[1:text.length() - 1].to_owned() +
    close +
    text[text.length() - 1:].to_owned()
  } else {
    open + text + close
  }
}
