///|
test "portable member names retain relative components" {
  assert_eq(components("a//./b/"), ["a", "b"])
  assert_eq(components("./"), [])
}

///|
test "portable member names reject parent roots and platform aliases" {
  for
    name in [
      "", "..", "d/../p", "/abs", "C:/p", "d\\p", "aux.txt", "d/CoM¹", "a.", "b ",
      "a:b", "x\u0000y",
    ] {
    try components(name) catch {
      ArchiveError(_) => ()
    } noraise {
      _ => fail("accepted member " + name)
    }
  }
}

///|
async test "a bad selected member leaves the extraction directory absent" {
  let parent = @fs.tmpdir(prefix="archivefs-selection-")
  defer @fs.remove(parent, recursive=true)
  let output = parent + "/out"
  let first : Member = { name: "first", content: Regular(b"a"), }
  let invalid : Array[Member] = [
    { name: "FIRST", content: Regular(b"b"), },
    { name: "first/child", content: Regular(b"b"), },
    { name: "missing", content: Special, },
    { name: "/absolute", content: Directory, },
  ]
  for entry in invalid {
    try extract([first, entry], output) catch {
      ArchiveError(_) => ()
      other => raise other
    } noraise {
      _ => fail("invalid member was extracted")
    }
    assert_false(@fs.exists(output))
  }
}

///|
test "extraction detects conflicts across overlapping destination directories" {
  let plan = ExtractionPlan::new()
  let entry : Member = { name: "sub/a", content: Regular(b"first"), }
  ignore(plan.add(entry, directory="outer"))
  ignore(plan.add({ ..entry, name: "a", }, directory="other"))
  try plan.add({ ..entry, name: "a", }, directory="outer/sub") catch {
    ArchiveError(message) => assert_eq(message, "conflicting member: a")
  } noraise {
    _ => fail("overlapping file destinations were accepted")
  }
}

///|
async test "invalid directory bounds fail before any ZIP read" {
  for size in [-1L, MAX_BYTES.to_int64() + 1L] {
    try zip_directory(size, _ => fail("invalid range read")) catch {
      ArchiveError(_) => ()
      error => raise error
    } noraise {
      _ => fail("invalid archive length")
    }
  }
}

///|
async test "cancellation rolls back a partial write but a completed file survives a reporting failure" {
  let root = @fs.tmpdir(prefix="archivefs-create-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/file"
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      ignore(
        create_new(path, file => {
          file.write(b"partial")
          group.return_immediately()
        }),
      )
    })
  })
  assert_false(@fs.exists(path))
  let entry : Member = { name: "file", content: Regular(b"complete"), }
  try
    extract([entry], root, on_create=(_, _) => raise ArchiveError("report"))
  catch {
    ArchiveError("report") => ()
    error => raise error
  } noraise {
    _ => fail("lost reporting error")
  }
  assert_eq(@fs.read_binary(path), b"complete")
}

///|
async test "an occupied backup keeps both files intact and releases staging" {
  let root = @fs.tmpdir(prefix="archivefs-backup-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/file"
  @fs.write_binary(path, b"original")
  @fs.write_binary(path + "~", b"backup")
  try replace_regular(path, b"new", backup="~") catch {
    @os_error.OsError(AlreadyExists, ..) => ()
    error => raise error
  } noraise {
    _ => fail("replaced occupied backup")
  }
  assert_eq(@fs.read_binary(path), b"original")
  assert_eq(@fs.read_binary(path + "~"), b"backup")
  assert_eq(@fs.readdir(root, include_hidden=true).length(), 2)
}
