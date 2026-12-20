///|
async test "realpath missing and strip modes preserve physical link semantics" {
  let root = @fs.tmpdir(prefix="mooncmd-realpath-o10")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/existing/child", recursive=true)
  @fs.write_binary(root + "/file", b"data")
  let canonical_root = @fs.realpath(root)
  let lexical_root = @path.Path(root).resolve().to_string()
  assert_eq(
    resolve(root + "/missing/../new", Missing, Strip),
    lexical_root + @path.sep.to_string() + "new",
  )
  assert_eq(
    resolve(root + "/file/../new", Missing, Physical),
    canonical_root + @path.sep.to_string() + "new",
  )
  try resolve(root + "/file/../new", AllButLast, Strip) catch {
    error => assert_eq(@pathresolve.error_text(error), "Not a directory")
  } noraise {
    _ => fail("non-directory components require -m")
  }
  let absent = root + "/missing/./child/"
  assert_eq(
    resolve(absent, AllButLast, Strip),
    @platform.normalize_input_separators(lexical_root + "/missing/child"),
  )
  for mode in [Physical, Logical] {
    try resolve(absent, AllButLast, mode) catch {
      error =>
        assert_eq(@pathresolve.error_text(error), "No such file or directory")
    } noraise {
      _ => fail("missing parent accepted")
    }
  }
  if @platform.symbolic_link_creation_supported() {
    @fs.symlink(target="existing/child", root + "/link")
    assert_eq(
      resolve(root + "/link/../new", Missing, Physical),
      @platform.normalize_input_separators(canonical_root + "/existing/new"),
    )
    assert_eq(
      resolve(root + "/link/../new", Missing, Strip),
      @platform.normalize_input_separators(lexical_root + "/new"),
    )
    assert_eq(
      resolve(root + "/link/../new/", AllButLast, Logical),
      @platform.normalize_input_separators(canonical_root + "/new"),
    )
    assert_eq(
      resolve(root + "/link/..", Existing, Physical),
      @platform.normalize_input_separators(canonical_root + "/existing"),
    )
    @fs.symlink(target="missing", root + "/dangling")
    try resolve(root + "/dangling/new", Missing, Physical) catch {
      error => assert_true(error is @pathresolve.ReadlinkBoundary(_))
    } noraise {
      _ => fail("unresolved physical links require readlink")
    }
  }
}
