///|
async fn capture_shell(
  script : String,
  environment : Map[String, String],
  cwd : String,
  error~ : &@io.BinaryWriter = @stdio.stderr,
) -> (Int32, String) {
  let bytes = @buffer.Buffer()
  let output = @stream.sink("shell output", data => bytes.write_bytesview(data))
  let session = @shell.Session::new(
    name="make",
    env=environment,
    cwd~,
    output~,
    error~,
  )
  let status = execute_shell(session, script, error~)
  let data = bytes.to_bytes()
  let length = data.find(b"\x00").unwrap_or(data.length())
  let text = @utf8.decode(data[:length]) catch {
    _ => raise MakeError("shell output before its first NUL is not valid UTF-8")
  }
  (status, text)
}

///|
async fn execute_shell(
  session : @shell.Session,
  script : String,
  error~ : &@io.BinaryWriter = @stdio.stderr,
) -> Int32 {
  session.run(script) catch {
    @shell.ShellError(message) => {
      // A shell-language error is the shell's exit status, not a make variable
      // expansion error. Keep bytes already written by that shell invocation.
      error.write(@utf8.encode("sh: \{message}\n"))
      2
    }
    error => raise error
  }
}
