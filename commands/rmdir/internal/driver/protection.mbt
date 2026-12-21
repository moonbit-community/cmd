///|
fn protects_working_directory(path : String) -> Bool {
  let target = @path.Path(@platform.normalize_input_separators(path))
  guard @env.current_dir() is Some(current) else {
    let normalized = target.normalize()
    let name = @fsops.strip_source_slashes(normalized.to_string())
    return (normalized.is_absolute() && normalized == normalized.dirname()) ||
      name == "." ||
      name == ".." ||
      name.has_prefix(".." + @path.sep.to_string())
  }
  let cwd = @path.Path(current).normalize()
  let absolute = (if target.is_absolute() { target } else { cwd.join(target) }).normalize()
  (absolute.is_absolute() && absolute == absolute.dirname()) ||
  @pathresolve.inside(
    cwd.to_string(),
    @fsops.strip_source_slashes(absolute.to_string()),
  )
}
