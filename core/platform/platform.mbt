///|
#derive(Eq, Debug)
pub(all) enum StandardStream {
  Stdin
  Stdout
  Stderr
}

///|
/// Terminal-sensitive output is command policy, not a side effect of reading
/// stdin. `IfTerminal` is suitable only when the pinned upstream command uses
/// dynamic terminal feedback for that stream.
#derive(Eq, Debug)
pub(all) enum TerminalPolicy {
  Silent
  IfTerminal
}

///|
pub fn is_windows() -> Bool {
  @async.platform is Windows
}

///|
pub fn permission_mutation_supported() -> Bool {
  !is_windows()
}

///|
pub fn symbolic_link_creation_supported() -> Bool {
  !is_windows()
}

///|
pub fn permission_reads_supported() -> Bool {
  false
}

///|
pub fn normalize_input_separators(path : String) -> String {
  if !is_windows() {
    return path
  }
  path.replace_all(old="/", new="\\")
}

///|
/// Preserve the operand's spelling, including the separator after a UNC share.
/// The host path API does not expose a Windows root separately.
pub fn windows_root(path : StringView) -> StringView {
  fn separator(i : Int32) -> Bool {
    i < path.length() && path[i] is ('/' | '\\')
  }
  fn end(start : Int32) -> Int32 {
    for i in start..<path.length() {
      if separator(i) {
        return i + 1
      }
    }
    path.length()
  }
  if path is ['A'..<='Z' | 'a'..<='z', ':', ..] {
    return path[:if separator(2) { 3 } else { 2 }]
  }
  guard separator(0) else { return "" }
  guard separator(1) && !separator(2) else { return path[:1] }
  if separator(3) && path[2] is ('?' | '.') {
    return path[:end(4)]
  }
  let mut share = end(2)
  while separator(share) {
    share += 1
  }
  if share == path.length() {
    path[:1]
  } else {
    path[:end(share)]
  }
}

///|
/// A character device can be /dev/null. Without a public isatty operation,
/// no standard stream can be proven to support automatic terminal output.
pub fn terminal_output_enabled(
  _policy : TerminalPolicy,
  _stream : StandardStream,
) -> Bool {
  false
}

///|
pub extend StandardStream with Eq::{not_equal, equal}

///|
pub extend StandardStream with @debug.Debug::{to_repr}

///|
pub extend TerminalPolicy with Eq::{not_equal, equal}

///|
pub extend TerminalPolicy with @debug.Debug::{to_repr}
