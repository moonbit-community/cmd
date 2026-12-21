///|
pub fn current_dir() -> String? {
  @env.current_dir().map(normalize_path)
}

///|
fn normalize_windows_path(path : String) -> String {
  let path = path.replace_all(old="\\", new="/")
  if path.strip_prefix("//?/UNC/") is Some(rest) {
    "//" + rest.to_owned()
  } else {
    path.strip_prefix("//?/").unwrap_or(path[:]).to_owned()
  }
}

///|
/// Internal lexical paths use slash separators on all hosts.
pub fn normalize_path(path : String) -> String {
  if is_windows() {
    normalize_windows_path(path)
  } else {
    path
  }
}

///|
pub fn env_var(name : String) -> String? {
  @env.get_env_var(name)
}

///|
pub fn exit(code : Int32) -> Unit {
  @env.exit(code)
}

///|
pub fn is_windows() -> Bool {
  @platform.is_windows()
}

///|
pub fn now_nanos() -> Int64 {
  @async.now() * 1000000L
}

///|
pub fn hostname() -> String? {
  match @env.get_env_var("HOSTNAME") {
    Some(name) => Some(name)
    None => @env.get_env_var("COMPUTERNAME")
  }
}

///|
pub fn is_tty(_fd : Int32) -> Capability[Bool] {
  Unavailable("terminal detection requires a released public MoonBit API")
}

///|
pub fn stdin_is_readable() -> Capability[Bool] {
  match @async.platform {
    Linux | MacOS => {
      let kind = @terminal.descriptor_kind(0) catch {
        _ => return Available(false)
      }
      Available(kind is (Regular | Pipe | Socket))
    }
    _ =>
      Unavailable(
        "stdin type detection requires a released public MoonBit API; specify a path or -",
      )
  }
}

///|
pub async fn read_fd(
  fd : Int32,
  buf : FixedArray[Byte],
  start : Int32,
  len : Int32,
) -> Int32 {
  guard fd == 0 else {
    raise IoError::other(Unsupported, "use File::read for file handles")
  }
  if len == 0 {
    return 0
  }
  @stdio.stdin.read_into(buf.mut_view(start~, end=start + len)) catch {
    e => raise from_error(e)
  }
}

///|
pub async fn write_fd(
  fd : Int32,
  buf : FixedArray[Byte],
  start : Int32,
  len : Int32,
) -> Unit {
  let bytes = Bytes::from_array(buf[start:start + len])
  match fd {
    1 => @stdio.stdout.write(bytes) catch { e => raise from_error(e) }
    2 => @stdio.stderr.write(bytes) catch { e => raise from_error(e) }
    _ =>
      raise IoError::other(
        Unsupported,
        "unsupported standard output descriptor",
      )
  }
}
