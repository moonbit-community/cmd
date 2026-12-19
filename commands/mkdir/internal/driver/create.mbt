///|
priv suberror ParentPermissionUnavailable {
  ParentPermissionUnavailable(String)
}

///|
async fn directory_exists(path : String) -> Bool {
  try @fs.kind(path) catch {
    @os_error.OSError(_) as error if error.is_ENOENT() => false
    error => raise error
  } noraise {
    kind => kind is Directory
  }
}

///|
// Creating an earlier component can make a trailing "." or ".." exist.
// Accept EEXIST only for a directory, and never chmod an existing leaf.
async fn make_directory(
  path : String,
  permission : Int32,
  parents~ : Bool,
) -> Bool {
  @fs.mkdir(path, permission~) catch {
    @os_error.OSError(_) as err if parents &&
      err.is_EEXIST() &&
      directory_exists(path) => return false
    err => raise err
  }
  true
}

///|
async fn create_parents(path : String, verbose : Bool) -> Unit {
  let pending : Array[String] = []
  let mut ancestor = path
  while !directory_exists(ancestor) {
    pending.push(ancestor)
    let parent = @fsops.dirname(ancestor)
    if parent == ancestor {
      break
    }
    ancestor = parent
  }
  for index in pending.length()>..0 {
    let directory = pending[index]
    if !make_directory(directory, 0o777, parents=true) {
      continue
    }
    if verbose {
      @stdio.stdout.write("mkdir: created directory '\{directory}'\n")
    }
    // Public access checks can detect an unusable new ancestor. They cannot
    // recover its raw mode or the process umask, including under ACLs or
    // elevated privileges, so do not guess a chmod mask to add owner bits.
    if @platform.permission_mutation_supported() &&
      (!@fs.can_write(directory) || !@fs.can_execute(directory)) {
      raise ParentPermissionUnavailable(directory)
    }
  }
}

///|
fn mkdir_error(error : Error) -> String {
  match error {
    @os_error.OSError(_) as error if error.is_ENOENT() =>
      "No such file or directory"
    @os_error.OSError(_) as error if error.is_ENOTDIR() => "Not a directory"
    @os_error.OSError(_) as error if error.is_EACCES() => "Permission denied"
    @os_error.OSError(_) as error if error.is_EEXIST() => "File exists"
    _ => error.to_string()
  }
}
