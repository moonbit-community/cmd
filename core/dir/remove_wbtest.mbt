///|
test "probe_path strips trailing separators while preserving POSIX and Windows roots" {
  for
    (path, expected) in [
      ("", ""),
      ("/", "/"),
      ("///", "/"),
      ("dir/", "dir"),
      ("dir///", "dir"),
      ("/dir/sub/", "/dir/sub"),
      ("dir\\", "dir\\"),
    ] {
    assert_eq(probe_path(path, windows=false), expected[:], msg=path)
  }
  for
    (path, expected) in [
      ("", ""),
      ("\\", "\\"),
      ("\\\\\\", "\\"),
      ("/", "/"),
      ("junction\\", "junction"),
      ("junction/", "junction"),
      ("junction/\\/", "junction"),
      ("C:", "C:"),
      ("C:\\", "C:\\"),
      ("C:\\\\\\", "C:\\"),
      ("C:/", "C:/"),
      ("C:junction\\", "C:junction"),
      ("C:\\dir\\junction\\", "C:\\dir\\junction"),
      ("\\\\host\\share\\", "\\\\host\\share\\"),
      ("\\\\host\\share\\\\\\", "\\\\host\\share\\"),
      ("\\\\host\\share\\junction\\", "\\\\host\\share\\junction"),
      ("\\\\?\\C:\\", "\\\\?\\C:\\"),
      ("\\\\?\\C:\\junction\\", "\\\\?\\C:\\junction"),
    ] {
    assert_eq(probe_path(path, windows=true), expected[:], msg=path)
  }
}

///|
async test "remove rejects non-directories and follows platform link semantics" {
  let root = @fs.tmpdir(prefix="cmd-dir-remove-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/empty")
  remove(root + "/empty")
  assert_false(@fs.exists(root + "/empty"))
  @fs.mkdir(root + "/empty-slashed")
  remove(root + "/empty-slashed/")
  assert_false(@fs.exists(root + "/empty-slashed"))
  @fs.write_text(root + "/file", "keep")
  for recursive in [false, true] {
    try remove(root + "/file", recursive~) catch {
      @os_error.OsError(NotDirectory, ..) => ()
      err => fail("expected NotDirectory, got \{err}")
    } noraise {
      _ => fail("expected NotDirectory for regular file")
    }
  }
  assert_eq(@fs.read_text(root + "/file"), "keep")
  @fs.mkdir(root + "/target")
  @fs.write_text(root + "/target/kept", "retained")
  if @async.platform is Windows {
    @fs.symlink(root + "/junction", target=root + "/target")
    try remove(root + "/junction\\", recursive=true) catch {
      @os_error.OsError(NotDirectory, ..) => ()
      err => fail("expected NotDirectory for recursive junction, got \{err}")
    } noraise {
      _ => fail("expected NotDirectory for recursive junction")
    }
    assert_eq(@fs.kind(root + "/junction", follow_symlink=false), SymLink)
    remove(root + "/junction\\")
    assert_false(@fs.exists(root + "/junction"))
    assert_eq(@fs.read_text(root + "/target/kept"), "retained")
    @fs.mkdir(root + "/ephemeral")
    @fs.symlink(root + "/dangling", target=root + "/ephemeral")
    remove(root + "/ephemeral")
    assert_eq(@fs.kind(root + "/dangling", follow_symlink=false), SymLink)
    try remove(root + "/dangling") catch {
      @os_error.OsError(NotDirectory, ..) => ()
      err => fail("expected NotDirectory for dangling link, got \{err}")
    } noraise {
      _ => fail("expected NotDirectory for dangling link")
    }
    assert_eq(@fs.kind(root + "/dangling", follow_symlink=false), SymLink)
  } else {
    @fs.symlink(root + "/link", target=root + "/target", force_symlink=true)
    for path in [root + "/link", root + "/link/"] {
      for recursive in [false, true] {
        try remove(path, recursive~) catch {
          @os_error.OsError(NotDirectory, ..) => ()
          err => fail("expected NotDirectory for \{path}, got \{err}")
        } noraise {
          _ => fail("expected NotDirectory for \{path}")
        }
      }
    }
    assert_eq(@fs.kind(root + "/link", follow_symlink=false), SymLink)
    assert_eq(@fs.read_text(root + "/target/kept"), "retained")
    @fs.symlink(
      root + "/dangling",
      target=root + "/missing",
      force_symlink=true,
    )
    try remove(root + "/dangling") catch {
      @os_error.OsError(NotDirectory, ..) => ()
      err => fail("expected NotDirectory for dangling symlink, got \{err}")
    } noraise {
      _ => fail("expected NotDirectory for dangling symlink")
    }
    for recursive in [false, true] {
      try remove(root + "/dangling/", recursive~) catch {
        @os_error.OsError(NotFound, ..) => ()
        err =>
          fail(
            "expected NotFound for trailing-slash dangling symlink, got \{err}",
          )
      } noraise {
        _ => fail("expected NotFound for trailing-slash dangling symlink")
      }
    }
    assert_eq(@fs.kind(root + "/dangling", follow_symlink=false), SymLink)
  }
}
