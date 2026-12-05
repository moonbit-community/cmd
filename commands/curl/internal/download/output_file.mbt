///|
async fn cleanup_file_if_exists(path : String) -> Unit {
  try @fs.kind(path, follow_symlink=false) catch {
    @os_error.OSError(_) as err if err.is_ENOENT() => return
    err => raise err
  } noraise {
    Directory =>
      raise @fsops.FsOpError("temporary path is a directory: '\{path}'")
    _ => @fs.remove(path)
  }
}

///|
async fn open_numbered(path : String) -> (String, @fs.File)? {
  let length = @utf8.encode(path).length()
  for number = 0 {
    let suffix = if number == 0 { "" } else { ".\{number}" }
    // curl limits the numbered path buffer to 1,024 bytes. The original
    // filename goes directly to open and has no such limit.
    if number > 0 && length + suffix.length() > 1024 {
      return None
    }
    let candidate = path + suffix
    let file = @fsops.open_output(candidate, CreateNew) catch {
      @os_error.OSError(_) as err if err.is_EINTR() => continue number
      @os_error.OSError(code, ..) as err if number < 99 => {
        let collision = err.is_EEXIST() ||
          (code == 21 && !(@async.platform is Windows)) ||
          (
            @async.platform is Windows &&
            err.is_EACCES() &&
            (try @fs.kind(candidate) == Directory catch {
              @os_error.OSError(_) => false
              other => raise other
            })
          )
        guard collision else { raise err }
        continue number + 1
      }
      err => raise err
    }
    return Some((candidate, file))
  }
}
