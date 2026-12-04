///|
fn os_message(error : @os_error.OsError) -> String {
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    _ => error.to_string()
  }
}

///|
async fn listed_names(path : String) -> Array[Bytes] {
  if path.is_empty() {
    raise Failure("cannot open '' for reading: No such file or directory")
  }
  async fn scan(reader : &@io.BinaryReader) -> Array[Bytes] {
    let scanner = @stream.LineScanner::from_binary(reader, delimiter=b'\x00')
    let names = []
    while scanner.next() is Some(line) {
      names.push(line.data)
    }
    names
  }
  async fn read(reader : &@io.BinaryReader) -> Array[Bytes] {
    scan(reader) catch {
      err => {
        let message = if path != "-" &&
          (try (@fs.kind(path, follow_symlink=true) is Directory) catch {
            _ => false
          }) {
          "Is a directory"
        } else {
          match @stream.transport_cause(err) {
            @os_error.OsError(_) as cause => os_message(cause)
            cause => cause.to_string()
          }
        }
        raise Failure(
          @quoting.shell_name(path, colon=true) + ": read error: " + message,
        )
      }
    }
  }
  if path == "-" {
    return read(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(_) as e => {
      if (try (@fs.kind(path, follow_symlink=true) is Directory) catch {
          _ => false
        }) {
        raise Failure(
          @quoting.shell_name(path, colon=true) + ": read error: Is a directory",
        )
      }
      raise Failure(
        "cannot open " +
        @quoting.shell_name(path, force=true) +
        " for reading: " +
        os_message(e),
      )
    }
    err => raise err
  }
  defer file.close()
  read(file)
}

///|
fn default_unit() -> @blocksize.UnitSize {
  for name in ["DU_BLOCK_SIZE", "BLOCK_SIZE", "BLOCKSIZE"] {
    if @env.get_env_var(name) is Some(value) {
      return @blocksize.parse(value, option=name) catch {
        _ =>
          Fixed(
            if @env.get_env_var("POSIXLY_CORRECT") is Some(_) {
              512UL
            } else {
              1024UL
            },
          )
      }
    }
  }
  Fixed(
    if @env.get_env_var("POSIXLY_CORRECT") is Some(_) {
      512UL
    } else {
      1024UL
    },
  )
}
