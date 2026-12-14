///|
test "Windows remote names sanitize devices and trailing periods" {
  for
    (name, expected) in [
      ("CON", "_CON"),
      ("com1.txt", "com1_txt"),
      ("CON .log", "CON _log"),
      ("clock$", "_clock$"),
      ("COM10", "COM10"),
      ("a|b*.", "a_b_"),
      ("plain%20name", "plain%20name"),
    ] {
    assert_eq(windows_filename(name), expected)
  }
}

///|
async test "temporary cleanup is idempotent and refuses directories" {
  let root = @fs.tmpdir(prefix="mooncmd-fsops-cleanup")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let file = @fsops.join(root, "file")
  @fs.write_file(file, b"temporary")
  cleanup_file_if_exists(file)
  cleanup_file_if_exists(file)
  assert_false(@fs.exists(file))
  let directory = @fsops.join(root, "directory")
  @fs.mkdir(directory)
  try cleanup_file_if_exists(directory) catch {
    _ => assert_true(@fs.exists(directory))
  } noraise {
    _ => fail("file cleanup must not remove a directory")
  }
}

///|
async test "concurrent numbered outputs reserve distinct files without replacing the original" {
  let dir = @fs.tmpdir(prefix="curl-numbered")
  defer @async.protect_from_cancel(() => @fs.rmdir(dir, recursive=true))
  let base = @fsops.join(dir, "report")
  @fs.write_file(base, "original")
  @async.with_task_group(group => {
    for i in 1..<=4 {
      group.spawn_bg(() => {
        let (_, file) = open_numbered(base).unwrap()
        defer file.close()
        file.write(i.to_string())
      })
    }
  })
  let values = []
  for i in 1..<=4 {
    values.push(@fs.read_file(base + ".\{i}").text())
  }
  values.sort()
  assert_eq(values, ["1", "2", "3", "4"])
  assert_eq(@fs.read_file(base).text(), "original")
}

///|
async test "a local download never truncates its input after the first block" {
  let root = @fs.tmpdir(prefix="curl-same-file")
  defer @async.protect_from_cancel(() => @fs.rmdir(root, recursive=true))
  let path = @fsops.join(root, "data")
  let original = Bytes::makei(262144, i => (i % 251).to_byte())
  @fs.write_file(path, original)
  let url = "file:///" +
    path.replace_all(old="\\", new="/").trim_start(chars="/").to_owned()
  try
    transfer_file(
      url,
      FileOutput(
        path~,
        mode=Truncate,
        content_disposition=false,
        remove_on_error=true,
      ),
      head=false,
      upload_file=None,
    )
  catch {
    FileTransferError(23, _) => ()
    err => raise err
  } noraise {
    _ => fail("accepted the input file as output")
  }
  assert_eq(@fs.read_file(path).binary(), original)
}

///|
async test "file ranges cross read buffers without skipping or repeating bytes" {
  let root = @fs.tmpdir(prefix="curl-file-range")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let input = @fsops.join(root, "input")
  let path = @fsops.join(root, "output")
  let original = Bytes::makei(140000, i => (i % 251).to_byte())
  @fs.write_file(input, original)
  let url = "file:///" +
    input.replace_all(old="\\", new="/").trim_start(chars="/").to_owned()
  transfer_file(
    url,
    FileOutput(
      path~,
      mode=Truncate,
      content_disposition=false,
      remove_on_error=false,
    ),
    head=false,
    upload_file=None,
    range=ByteRange::parse("1500-133000").0,
  )
  assert_eq(@fs.read_file(path).binary(), original[1500:133001].to_owned())
}
