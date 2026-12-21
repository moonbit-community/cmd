///|
fn walk_parser(depth~ : Bool = false, max_depth~ : Int32 = 10) -> Parser {
  {
    ..find_parser([], { files: [], }, []),
    max_depth,
    depth_first: depth,
    explicit_depth: depth,
  }
}

///|
async test "find rejects predicates and listings that require unavailable metadata" {
  for
    option in [
      "-ls", "-fls", "-perm", "-user", "-group", "-uid", "-gid", "-links", "-nouser",
      "-nogroup",
    ] {
    let args = match option {
      "-ls" | "-nouser" | "-nogroup" => [option]
      "-perm" => [option, "u+rw,g=u"]
      _ => [option, "1000"]
    }
    let parser = find_parser(args, { files: [], }, [])
    try parser.parse() catch {
      @expression.ParseError(message) =>
        assert_eq(message, "unsupported file metadata for \{option}")
      err => raise err
    } noraise {
      _ => fail("unexpectedly accepted \{option}")
    }
  }
}

///|
async test "daystart preserves time predicates parsed before the switch" {
  let started : @fsops.FileTimestamp = {
    seconds: 1710043200L,
    nanoseconds: 123456789,
  }
  let parser = {
    ..find_parser(
      ["-mtime", "0", ",", "-daystart", "-daystart", "-mmin", "0"],
      { files: [], },
      [],
    ),
    now: started,
  }
  guard parser.parse()
    is Comma(
      TimeAge(ModificationTime, rolling, ..),
      TimeAge(ModificationTime, calendar, ..),
    ) else {
    fail("expected a day test before the switch and a minute test after it")
  }
  assert_eq(rolling.reference.seconds, started.seconds - 86400L)
  assert_eq(rolling.reference.nanoseconds, started.nanoseconds)
  assert_true(calendar.reference.seconds > started.seconds)
  assert_true(calendar.reference.seconds <= started.seconds + 86400L)
  assert_eq(calendar.reference.nanoseconds, 0)
}

///|
async test "find prune and maxdepth avoid directory enumeration" {
  let root = @fs.tmpdir(prefix="mooncmd-find-descent")
  defer @fs.remove(root, recursive=true)
  let outputs : FindOutputs = { files: [], }
  for
    (parser, expression) in [
      (walk_parser(max_depth=0), @expression.Always(false)),
      (walk_parser(), @expression.And(Prune, Always(false))),
      (walk_parser(max_depth=0), @expression.And(Always(false), Empty)),
      (walk_parser(max_depth=0), @expression.And(Empty, Always(false))),
    ] {
    assert_false(
      walk_find(Paths([root].iter()), parser, expression, outputs, read_directory=_ => {
        fail("this visit must not open the directory")
      }),
    )
  }
}

///|
async test "find postorder enumerates only to descend or evaluate empty" {
  let root = @fs.tmpdir(prefix="mooncmd-find-postorder")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/child", "payload")
  let outputs : FindOutputs = { files: [], }
  let calls : Array[String] = []
  assert_false(
    walk_find(
      Paths([root].iter()),
      walk_parser(depth=true),
      Always(false),
      outputs,
      read_directory=path => {
        calls.push(path)
        @fswalk.read_directory(path)
      },
    ),
  )
  assert_eq(calls, [root])
  calls.clear()
  assert_false(
    walk_find(
      Paths([root].iter()),
      walk_parser(max_depth=0),
      // A constant false can move ahead of -empty; -type keeps this an
      // evaluated directory read under the default GNU optimization profile.
      And(Empty, Kind(Set([b'f']))),
      outputs,
      read_directory=path => {
        calls.push(path)
        @fswalk.read_directory(path)
      },
    ),
  )
  assert_eq(calls, [root])
}

///|
async test "find evaluates children in filesystem enumeration order" {
  let root = @fs.tmpdir(prefix="mooncmd-find-order")
  defer @fs.remove(root, recursive=true)
  for name in ["z", "a", "m"] {
    @fs.mkdir(root + "/" + name)
  }
  let calls = []
  let outputs : FindOutputs = { files: [], }
  assert_false(
    walk_find(Paths([root].iter()), walk_parser(), Always(false), outputs, read_directory=path => {
      calls.push(path)
      if path == root {
        ["z", "a", "m"]
      } else {
        []
      }
    }),
  )
  assert_eq(calls, [root, root + "/z", root + "/a", root + "/m"])
}
