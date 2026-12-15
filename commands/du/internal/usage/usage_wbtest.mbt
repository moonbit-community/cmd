///|
async test "an unreadable directory contributes its inode and reports the failed walk" {
  if @platform.is_windows() {
    return
  }
  let root = @fs.tmpdir(prefix="du-directory-count")
  defer @fs.remove(root, recursive=true)
  let locked = root + "/locked"
  @fs.mkdir(locked, permission=0)
  defer @fs.remove(locked)
  if @fs.can_read(locked) {
    return
  }
  let errors = []
  let rows = []
  let total = measure(
    [root],
    detail=All,
    links=Physical,
    count_links=false,
    inodes=true,
    emit=(path, n) => rows.push((path, n.size)),
    report=(path, error) => {
      assert_true(error is UnreadableDirectory)
      errors.push(path)
    },
  )
  assert_eq(errors, [locked])
  assert_eq(rows, [(locked, 1L), (root, 2L)])
  assert_eq(total.size, 2L)
}

///|
async test "one filesystem skips followed directory and file mounts and resets at each operand" {
  guard @async.platform is Linux else { return }
  let root = @fs.tmpdir(prefix="du-devices-")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/local", "kept")
  @fs.symlink(root + "/dir", target="/proc/sys/kernel/random")
  @fs.symlink(root + "/file", target="/proc/version")
  let rows = []
  let total = measure(
    [root, root + "/file"],
    detail=Summary,
    links=Logical,
    one_file_system=true,
    count_links=false,
    inodes=true,
    emit=(path, total) => rows.push((path, total.size)),
    report=(path, error) => fail(path + ": " + error.to_string()),
  )
  assert_eq(rows, [(root, 2L), (root + "/file", 1L)])
  assert_eq(total.size, 3L)
}
