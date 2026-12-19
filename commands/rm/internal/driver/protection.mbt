///|
/// GNU rm rejects final . and .. components, and preserves the filesystem root
/// by default. An explicitly named working directory is not an extra policy.
fn protects_removal_operand(
  path : String,
  preserve_root~ : Bool = true,
) -> Bool {
  let target = @path.Path(@platform.normalize_input_separators(path))
  if target.basename() is ("." | "..") {
    return true
  }
  guard preserve_root && target.is_absolute() else { return false }
  let normalized = target.normalize()
  normalized == normalized.dirname()
}
