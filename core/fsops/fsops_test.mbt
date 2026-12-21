///|
test "filesystem operands retain empty, absolute and parent-component paths" {
  assert_eq(@fsops.path_in("dir", ""), "")
  if !@platform.is_windows() {
    assert_eq(@fsops.path_in("a/link/..", "child"), "a/link/../child")
    assert_eq(@fsops.path_in("a", "/tmp/../child"), "/tmp/../child")
    assert_eq(@fsops.destination_in("target", "/"), "target")
  }
}

///|
async test "entry comparison uses the physical parent and the directory name" {
  if @platform.is_windows() {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-entry-names")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/sub")
  @fs.write_binary(root + "/a", b"")
  @fs.write_binary(root + "/.b", b"")
  @fs.write_binary(root + "/sub/a", b"")
  assert_false(@fsops.distinct_entries(root + "/a", root + "/sub/../a"))
  assert_true(@fsops.distinct_entries(root + "/a", root + "/.b"))
  assert_true(@fsops.distinct_entries(root + "/a", root + "/sub/a"))
}

///|
test "timestamp comparison keeps nanosecond ordering" {
  let earlier : @fsops.FileTimestamp = { seconds: 10L, nanoseconds: 999, }
  let later : @fsops.FileTimestamp = { seconds: 11L, nanoseconds: 0, }
  assert_eq(@fsops.compare_timestamps(earlier, later), -1)
  assert_eq(@fsops.compare_timestamps(later, earlier), 1)
  assert_eq(@fsops.compare_timestamps(earlier, earlier), 0)
}

///|
test "update modes and backup controls are explicit" {
  let source : @fsops.FileTimestamp = { seconds: 2L, nanoseconds: 1, }
  let target : @fsops.FileTimestamp = { seconds: 2L, nanoseconds: 0, }
  assert_eq(
    @fsops.overwrite_decision(UpdateOlder, source, Some(target)),
    ReplaceDestination,
  )
  assert_eq(
    @fsops.overwrite_decision(UpdateNone, source, Some(target)),
    SkipDestination,
  )
  assert_eq(@fsops.parse_backup_control("numbered"), NumberedBackup)
  assert_eq(@fsops.backup_control(Some("nu")), NumberedBackup)
  assert_eq(@fsops.backup_control(Some("nil")), ExistingBackup)
  assert_eq(@fsops.parse_update_mode("none-fail"), UpdateNoneFail)
}

///|
async test "an unrelated long backup version cannot invalidate a valid target name" {
  let root = @fs.tmpdir(prefix="mooncmd-backup-long")
  defer @fs.remove(root, recursive=true)
  let path = root + "/" + String::from_array(Array::make(140, 'd'))
  let number = String::from_array(Array::make(120, '9'))
  let unrelated = root + "/other.~" + number + "~"
  @fs.write_binary(path, b"old")
  @fs.write_binary(unrelated, b"unrelated")
  assert_eq(
    @fsops.backup_destination(path, NumberedBackup),
    Some(path + ".~1~"),
  )
  assert_false(@fs.exists(path))
  assert_eq(@fs.read_binary(path + ".~1~"), b"old")
  assert_eq(@fs.read_binary(unrelated), b"unrelated")
}

///|
async test "recursive removal does not follow a symbolic link" {
  if !@platform.symbolic_link_creation_supported() {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-fsops-link")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let target = @fsops.join(root, "target")
  let link = @fsops.join(root, "link")
  @fs.mkdir(target)
  @fs.write_binary(@fsops.join(target, "kept"), b"safe")
  @fs.symlink(link, target~)
  @fsops.remove_path(link, true)
  assert_true(@fs.exists(@fsops.join(target, "kept")))
  assert_false(@fs.exists(link))
}

///|
async test "output modes preserve create truncate and append semantics" {
  let root = @fs.tmpdir(prefix="mooncmd-fsops-output")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let path = @fsops.join(root, "output")
  let created = @fsops.open_output(path, CreateNew)
  created.write(b"first")
  created.close()
  try @fsops.open_output(path, CreateNew) catch {
    _ => ()
  } noraise {
    file => {
      file.close()
      fail("CreateNew must reject an existing path")
    }
  }
  let appended = @fsops.open_output(path, AppendOrCreate)
  appended.write(b"+second")
  appended.close()
  assert_eq(@fs.read_binary(path), b"first+second")
  let truncated = @fsops.open_output(path, CreateOrTruncate)
  truncated.write(b"last")
  truncated.close()
  assert_eq(@fs.read_binary(path), b"last")
}

///|
async test "restoring a backup never removes an occupied file or directory" {
  let root = @fs.tmpdir(prefix="fsops-restore-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/target"
  let backup = path + "~"
  @fs.write_binary(backup, b"original")
  for directory in [false, true] {
    if directory {
      @fs.mkdir(path)
    }
    let other = if directory { path + "/keep" } else { path }
    @fs.write_binary(other, b"other")
    try @fsops.restore_backup(path, backup) catch {
      @os_error.OsError(_, ..) => ()
      error => raise error
    } noraise {
      _ => fail("an occupied destination must block restoration")
    }
    assert_eq(@fs.read_binary(other), b"other")
    assert_eq(@fs.read_binary(backup), b"original")
    @fsops.remove_path(path, true)
  }
  @fsops.restore_backup(path, backup)
  assert_eq(@fs.read_binary(path), b"original")
  assert_true(@fsops.kind_if_exists(backup) is None)
}

///|
async test "empty backup suffix keeps the original under a distinct name" {
  let root = @fs.tmpdir(prefix="fsops-suffix-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/target"
  @fs.write_binary(path, b"original")
  assert_eq(
    @fsops.backup_destination(path, SimpleBackup, suffix=""),
    Some(path + "~"),
  )
  assert_true(@fsops.kind_if_exists(path) is None)
  assert_eq(@fs.read_binary(path + "~"), b"original")
}

///|
async test "directory transfers distinguish physical descendants from neighboring prefixes" {
  let root = @fs.tmpdir(prefix="fsops-nested-")
  defer @fs.remove(root, recursive=true)
  let source = root + "/dir"
  @fs.mkdir(source)
  @fs.mkdir(source + "/child")
  @fsops.ensure_not_nested_destination(source + "/", root + "/dir2")
  let targets = [source, source + "/child", source + "/child/missing"]
  if @platform.symbolic_link_creation_supported() {
    @fs.symlink(root + "/alias", target=source)
    targets.push(root + "/alias/new")
  }
  for target in targets {
    try @fsops.ensure_not_nested_destination(source + "/", target) catch {
      @fsops.FsOpError(message) =>
        assert_eq(message, "directory destination is inside the source")
      error => raise error
    } noraise {
      _ => fail("accepted a nested destination")
    }
  }
}

///|
async test "temporary cleanup removes files once and never removes directories" {
  let root = @fs.tmpdir(prefix="mooncmd-fsops-cleanup")
  defer @dir.remove(root, recursive=true)
  let file = @fsops.join(root, "file")
  @fs.write_binary(file, b"temporary")
  @fsops.remove_file_if_exists(file)
  @fsops.remove_file_if_exists(file)
  assert_false(@fs.exists(file))
  try @fsops.remove_file_if_exists(root) catch {
    @fsops.FsOpError(_) => assert_true(@fs.kind(root) is Directory)
    err => raise err
  } noraise {
    _ => fail("file cleanup must not remove an empty directory")
  }
}
