///|
/// Keep component spelling (including ./) for traversal and verbose output.
/// An absolute source contributes its components below the destination.
fn parent_target(directory : String, source : String) -> String {
  let path = @platform.normalize_input_separators(
    @fsops.strip_source_slashes(source),
  )
  let relative = if @platform.is_windows() {
    path[@platform.windows_root(path).length():].trim_start(chars="\\")
  } else {
    path.trim_start(chars="/")
  }
  @fsops.path_in(directory, relative.to_owned())
}

///|
/// Collect missing prefixes without creating them before tree validation.
async fn missing_parents(
  directory : String,
  source : String,
) -> Array[(String, String)] {
  let path = @platform.normalize_input_separators(
    @fsops.strip_source_slashes(source),
  )
  let windows = @platform.is_windows()
  let start = if windows { @platform.windows_root(path).length() } else { 0 }
  let missing = []
  let mut component = start
  for i in start..<path.length() {
    if path[i] != (if windows { '\\' } else { '/' }) {
      continue
    }
    let part = path[component:i]
    component = i + 1
    if part.is_empty() || part == "." || part == ".." {
      continue
    }
    let src = path[:i].to_owned()
    let dst = parent_target(directory, src)
    match @fsops.transfer_destination_kind(dst, follow_directory_link=true) {
      Some(Directory) => continue
      Some(_) =>
        raise CopyDiagnostic(
          "\{@quoting.shell_name(dst, force=true)} exists but is not a directory",
        )
      None => ()
    }
    let kind = @fs.kind(src) catch {
      err =>
        raise CopyDiagnostic(
          "failed to get attributes of \{@quoting.shell_name(src, force=true)}: \{@pathresolve.error_text(err)}",
        )
    }
    if kind != Directory {
      raise CopyDiagnostic(
        "failed to get attributes of \{@quoting.shell_name(src, force=true)}: Not a directory",
      )
    }
    missing.push((src, dst))
  }
  missing
}
