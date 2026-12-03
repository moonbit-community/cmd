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
async fn list_entries(
  path : String,
  delimiter : Byte,
  filenames~ : Bool,
) -> Array[String] {
  async fn read(reader : &@io.BinaryReader) -> Array[String] {
    let scanner = @stream.LineScanner::from_binary(reader, delimiter~)
    let names = []
    while scanner.next() is Some(line) {
      names.push(@utf8.decode(line.data))
    }
    names
  }
  if path == "-" {
    return read(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(_) as error =>
      if filenames {
        raise Failure("cannot open '\{path}' for reading: " + os_message(error))
      } else {
        raise Failure(
          "\{path}: " +
          os_message(error) +
          "\nTry 'du --help' for more information.",
        )
      }
    e => raise e
  }
  defer file.close()
  read(file)
}

///|
fn default_unit() -> @usage.UnitSize {
  for name in ["DU_BLOCK_SIZE", "BLOCK_SIZE", "BLOCKSIZE"] {
    if @env.get_env_var(name) is Some(value) {
      return @usage.output_unit(value) catch { _ => Fixed(1024L) }
    }
  }
  Fixed(
    if @env.get_env_var("POSIXLY_CORRECT") is Some(_) {
      512L
    } else {
      1024L
    },
  )
}
