///|
const REWRITE_ERROR : String = "rewriting an existing file requires public source mode metadata; use --dry-run or --output=-"

///|
fn stripped(name : String, count : Int32?) -> String raise @hunks.PatchError {
  if count == Some(0) && name.has_prefix("/") {
    raise @hunks.PatchError("absolute paths in patch headers are not supported")
  }
  guard @hunks.strip_components(name, count) is Some(selected) else {
    raise @hunks.PatchError("file name has too few components for --strip")
  }
  if selected
    .split("/")
    .any(part => part == "." || part == ".." || part.contains("\\")) {
    raise @hunks.PatchError("unsafe file name in patch header")
  }
  selected
}

///|
priv struct Target {
  label : String
  path : String
  operation : @hunks.Operation
}

///|
// Complete validation for every header before the first filesystem change.
async fn plan_targets(
  patches : Array[@hunks.FilePatch],
  explicit : String?,
  format : @hunks.Format?,
  directory : String,
  strip : Int32?,
  reverse~ : Bool,
  write_back~ : Bool,
  remove_empty~ : Bool,
  stdout~ : Bool,
  read_only~ : String,
) -> Array[(@hunks.FilePatch, Target?)] {
  let plan = []
  for patch in patches {
    let old_name = if reverse { patch.new_name } else { patch.old_name }
    let new_name = if reverse { patch.old_name } else { patch.new_name }
    let operation : @hunks.Operation = match (old_name, new_name) {
      ("/dev/null", "/dev/null") =>
        raise @hunks.PatchError("both patch file names are /dev/null")
      ("/dev/null", _) => Create
      (_, "/dev/null") => Delete
      _ => Modify
    }
    if explicit is None && old_name.is_empty() {
      if format != Some(Normal) {
        raise @hunks.PatchError(
          "**** Only garbage was found in the patch input.",
        )
      }
      plan.push((patch, None))
      continue
    }
    if write_back && operation == Modify && !remove_empty {
      raise @hunks.PatchError(REWRITE_ERROR)
    }
    let label = match explicit {
      Some(path) => path
      None =>
        stripped(if operation == Create { new_name } else { old_name }, strip)
    }
    let path = if directory == "." {
      label
    } else {
      @fsops.path_in(directory, label)
    }
    plan.push((patch, Some({ label, path, operation, })))
    if !stdout {
      let kind = @fsops.kind_if_exists(path)
      if kind is Some(Regular) && read_only != "ignore" && !@fs.can_write(path) {
        let message = "File \{label} is read-only"
        if read_only == "fail" {
          raise @hunks.PatchError(message)
        }
        @stdio.stderr.text.write("patch: warning: \{message}\n")
      }
      if kind is Some(kind) && kind != @fs.FileKind::Regular {
        raise @hunks.PatchError("output is not a regular file: '\{path}'")
      }
    }
  }
  plan
}
