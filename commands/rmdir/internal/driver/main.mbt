///|
async fn ignored_removal_failure(
  path : String,
  error : @os_error.OsError,
) -> Bool {
  let @os_error.OsError(kind, raw_code=code, ..) = error
  if kind is (NotEmpty | AlreadyExists) {
    return true
  }
  // GNU also checks nonemptiness after permission, read-only and busy errors.
  // Never let that check turn a non-directory or symbolic link into success.
  let may_mask_nonempty = kind == AccessDenied ||
    (!(@async.platform is Windows) && (code == 1 || code == 16 || code == 30))
  if !may_mask_nonempty {
    return false
  }
  try
    @fs.kind(path, follow_symlink=false) == Directory &&
    !@fs.readdir(path, include_hidden=true, include_special=false, sort=false).is_empty()
  catch {
    _ => false
  }
}

///|
async fn remove_directory(
  path : String,
  ignore_non_empty : Bool,
  verbose : Bool,
) -> Bool {
  if verbose {
    @stdio.stdout.text.write("rmdir: removing directory, '\{path}'\n")
  }
  @dir.remove(path) catch {
    @os_error.OsError(_, ..) as error => {
      if ignore_non_empty && ignored_removal_failure(path, error) {
        return false
      }
      raise error
    }
    error => raise error
  }
  true
}

///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("rmdir: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("rmdir \{MODULE_VERSION}\n")
    return
  }
  let directories = parsed.operands
  let parents = parsed.contains("parents")
  let ignore_non_empty = parsed.contains("ignore-fail-on-non-empty")
  let verbose = parsed.contains("verbose")
  if directories.is_empty() {
    @stdio.stderr.text.write("rmdir: missing operand\n")
    @env.exit(1)
    return
  }
  let mut failed = false
  for directory in directories {
    let mut current = directory
    for ;; {
      let removed = remove_directory(current, ignore_non_empty, verbose) catch {
        err => {
          @stdio.stderr.text.write(
            "rmdir: failed to remove '\{current}': \{err}\n",
          )
          failed = true
          break
        }
      }
      if !removed || !parents {
        break
      }
      let parent = @fsops.dirname(current)
      if parent == current ||
        parent == "." ||
        protects_working_directory(parent) {
        break
      }
      current = parent
    }
  }
  if failed {
    @env.exit(1)
  }
}
