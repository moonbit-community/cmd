///|
priv suberror TestFailure {
  TestFailure(String)
}

///|
async fn verify_command(
  command : String,
  archive : String,
  data : Bytes,
) -> Unit {
  let temporary = @tempio.Directory::new(prefix="cmd-zip-test-")
  defer temporary.close()
  let path = temporary.path() + "/archive.zip"
  @archivefs.write_archive(path, data)
  let argument = "'" + path.replace_all(old="'", new="'\\''") + "'"
  let script = if command.contains("{}") {
    command.replace_all(old="{}", new=argument)
  } else {
    command + " " + argument
  }
  let session = @shell.Session::new(name="zip")
  if session.run(script) != 0 {
    raise TestFailure(archive)
  }
}
