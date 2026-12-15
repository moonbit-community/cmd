///|
async test "recursive copy rejects a destination inside its source" {
  let root = @fs.tmpdir(prefix="mooncmd-fsops")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let source = @fsops.join(root, "source")
  @fs.mkdir(@fsops.join(source, "child"), recursive=true)
  @fs.write_file(@fsops.join(source, "file"), b"content")
  try
    copy_one(source, @fsops.join(source, "child/copy"), copy_options())
  catch {
    _ => assert_false(@fs.exists(@fsops.join(source, "child/copy")))
  } noraise {
    _ => fail("expected nested-destination error")
  }
}

///|
async test "copy rejects unsafe overwrite without changing either file" {
  let root = @fs.tmpdir(prefix="mooncmd-copy-overwrite")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let source = @fsops.join(root, "source")
  let destination = @fsops.join(root, "destination")
  @fs.write_file(source, b"source bytes")
  @fs.write_file(destination, b"destination bytes")
  try copy_one(source, destination, copy_options()) catch {
    _ => {
      assert_eq(@fs.read_file(source).binary(), b"source bytes")
      assert_eq(@fs.read_file(destination).binary(), b"destination bytes")
    }
  } noraise {
    _ => fail("unsafe overwrite succeeded")
  }
  try copy_one(source, source, copy_options()) catch {
    _ => assert_eq(@fs.read_file(source).binary(), b"source bytes")
  } noraise {
    _ => fail("same-file overwrite succeeded")
  }
}

///|
async test "copy supports explicit no-preserve mode only for new files" {
  let root = @fs.tmpdir(prefix="mooncmd-copy-new")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let source = @fsops.join(root, "source")
  let destination = @fsops.join(root, "destination")
  let buffer = FixedArray::make(65536 * 2 + 7, b'\x00')
  for index in 0..<buffer.length() {
    buffer[index] = (index % 256).to_byte()
  }
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  @fs.write_file(source, bytes)
  try
    copy_one(source, destination, {
      ..copy_options(),
      preserve_permissions: true,
    })
  catch {
    _ => assert_false(@fs.exists(destination))
  } noraise {
    _ => fail("default copy cannot preserve source mode")
  }
  ignore(copy_one(source, destination, copy_options()))
  assert_eq(@fs.read_file(source).binary(), bytes)
  assert_eq(@fs.read_file(destination).binary(), bytes)
}

///|
async test "copy preflight rejects followed symbolic-link cycles before output" {
  if !@platform.symbolic_link_creation_supported() {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-fsops-cycle")
  defer (@fs.rmdir(root, recursive=true) catch { _ => () })
  let source = @fsops.join(root, "source")
  let destination = @fsops.join(root, "destination")
  @fs.mkdir(source)
  @fs.write_file(@fsops.join(source, "file"), b"content")
  @fs.symlink(@fsops.join(source, "loop"), target=source)
  try
    copy_one(source, destination, {
      ..copy_options(),
      traversal: FollowAllLinks,
    })
  catch {
    _ => assert_false(@fs.exists(destination))
  } noraise {
    _ => fail("expected symbolic-link cycle error")
  }
}

///|
async test "one file system creates the mount directory but copies a mounted file" {
  guard @async.platform is Linux else { return }
  let root = @fs.tmpdir(prefix="cp-devices-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/src")
  @fs.symlink(root + "/src/mount", target="/proc/sys/kernel/random")
  @fs.symlink(root + "/src/version", target="/proc/version")
  let options = {
    ..copy_options(),
    traversal: FollowAllLinks,
    mounts: Some(@mountinfo.Table::new()),
  }
  assert_true(copy_one(root + "/src", root + "/out", options))
  assert_eq(@fs.readdir(root + "/out/mount"), [])
  assert_eq(
    @fs.read_file(root + "/out/version").binary(),
    @fs.read_file("/proc/version").binary(),
  )
}

///|
async test "copy contents streams a followed device only when enabled for recursion" {
  guard @platform.symbolic_link_creation_supported() else { return }
  let root = @fs.tmpdir(prefix="cp-stream-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/src")
  @fs.symlink(root + "/src/null", target="/dev/null")
  let options = { ..copy_options(), traversal: FollowAllLinks, }
  try copy_one(root + "/src", root + "/out", options) catch {
    @fsops.FsOpError(message) =>
      assert_true(message.contains("unsupported source type"))
    err => raise err
  } noraise {
    _ => fail("special files require --copy-contents")
  }
  assert_false(@fs.exists(root + "/out"))
  assert_true(
    copy_one(root + "/src", root + "/out", { ..options, copy_contents: true, }),
  )
  assert_eq(@fs.read_file(root + "/out/null").binary(), b"")
}

///|
async test "sparse copies preserve mixed blocks and the last byte of trailing holes" {
  let root = @fs.tmpdir(prefix="cp-sparse-")
  defer @fs.rmdir(root, recursive=true)
  let data = FixedArray::make(65536 * 3 + 37, b'\x00')
  for index in [0, 4095, 65535, 65536, 100000] {
    data[index] = b'X'
  }
  let bytes = data.unsafe_reinterpret_as_bytes()
  @fs.write_file(root + "/source", bytes)
  let options = {
    ..copy_options(),
    operation: Contents(sparse=Always, reflink=Never),
  }
  assert_true(copy_one(root + "/source", root + "/target", options))
  assert_eq(@fs.read_file(root + "/target").binary(), bytes)
}
