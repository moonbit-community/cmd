///|
test "GNU version order compares stems before suffixes and keeps numeric ties" {
  // Each row is one equivalence class. sort -sV preserves order within it.
  let ordered = [
    [b""],
    [b"."],
    [b".."],
    [b".a"],
    [b"a~"],
    [b"a00", b"a", b"a0"],
    [b"a.aa"],
    [b"a1~"],
    [b"a01", b"a1"],
    [b"a1.a2.x"],
    [b"a1.gz"],
    [b"a1.tar.gz"],
    [b"a1a"],
    [b"a1+"],
    [b"a1.0"],
    [b"a1.0.tar"],
    [b"a1.2"],
    [b"a1.10"],
    [b"a1.!"],
    [b"a9.tar"],
    [b"a10"],
    [b"a.1"],
    [b"a\x80"],
    [b"a\xff"],
  ]
  for i, group in ordered {
    for left in group {
      for j, other in ordered {
        for right in other {
          let order = @filevercmp.compare(left, right)
          assert_eq(order < 0, i < j)
          assert_eq(order == 0, i == j)
        }
      }
    }
  }
}

///|
test "version numbers exceed machine integers and retain embedded NUL bytes" {
  let nines = Bytes::make(128, b'9')
  assert_true(@filevercmp.compare(nines, b"1" + Bytes::make(128, b'0')) < 0)
  assert_eq(@filevercmp.compare(b"0" + nines, nines), 0)
  assert_true(@filevercmp.compare(b"x\x009", b"x\x0010") < 0)
}
