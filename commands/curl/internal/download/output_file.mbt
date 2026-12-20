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
      @os_error.OsError(_, raw_code=4, ..) if !(@async.platform is Windows) =>
        continue number
      @os_error.OsError(kind, raw_code=code, ..) as err if number < 99 => {
        let collision = kind == AlreadyExists ||
          (code == 21 && !(@async.platform is Windows)) ||
          (
            @async.platform is Windows &&
            kind == AccessDenied &&
            (try @fs.kind(candidate) == Directory catch {
              @os_error.OsError(_, ..) => false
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
