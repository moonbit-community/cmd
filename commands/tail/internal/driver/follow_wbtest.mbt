///|
async test "name checks count unchanged polls and reset after appends" {
  guard !(@async.platform is Windows) else { return }
  let root = @fs.tmpdir(prefix="tail-polls-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/log"
  @fs.write_text(path, "")
  guard open_input(path, Name) is Regular(file) else { fail("missing log") }
  defer file.handle.close()
  assert_false(file.recheck(0L, 2L))
  @fs.write_text(path, "a", append=true, create_mode=OpenExisting)
  assert_false(file.recheck(1L, 2L))
  file.offset = 1L
  assert_false(file.recheck(1L, 2L))
  assert_true(file.recheck(1L, 2L))
  assert_false(file.recheck(1L, 2L))
  assert_true(file.recheck(1L, 0L))
}
