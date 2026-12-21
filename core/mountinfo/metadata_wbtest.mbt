///|
test "fdinfo retains unsigned inodes only for the entry itself" {
  let text = "pos:\t0\nflags:\t0100000\nmnt_id:\t123\nino:\t18446744073709551615\n"
  let direct = parse_descriptor(text, true)
  assert_eq(direct.mount_id, "123")
  assert_eq(direct.inode, Some(0xffffffffffffffffUL))
  assert_eq(parse_descriptor(text, false).inode, None)
  let reversed = parse_descriptor("ino: 42\nmnt_id: 9\n", true)
  assert_eq(reversed.mount_id, "9")
  assert_eq(reversed.inode, Some(42UL))
}

///|
test "mountinfo uses the device number across bind mounts and optional fields" {
  let table = Table::new()
  let snapshot = table.parse(
    "21 2 8:1 / / rw shared:1 - ext4 /dev/sda1 rw\n" +
    "22 21 8:1 /other /other\\040name rw - ext4 /dev/sda1 rw\n" +
    "23 21 0:291 / /proc rw - proc proc rw\n",
  )
  let mounts = snapshot.mounts
  let root = mounts["21"]
  assert_eq(root.device(), 2049UL)
  assert_eq(mounts["22"].device(), root.device())
  assert_eq(mounts["23"].device(), 0x100023UL)
  assert_eq(mounts["23"].kind, "proc")
  assert_eq(snapshot.root_type, Some("ext4"))
  let high : Mount = { major: 0x1000U, minor: 0x100U, kind: "ext4", }
  assert_eq(high.device(), 0x100000100000UL)
}

///|
async test "failed mount refresh cannot mix root and device records from different reads" {
  let table = Table::new()
  ignore(table.parse("1 0 8:1 / / rw - ext4 /dev/root rw\n"))
  try table.parse("2 0 0:8 / / rw - tmpfs tmpfs rw\nincomplete\n") catch {
    Failure(_) => ()
    error => raise error
  } noraise {
    _ => fail("accepted a partial mount table")
  }
  assert_true(table.classify("ext4") is Root)
  assert_true(table.classify("tmpfs") is Absent)
  assert_eq(table.lookup("1").device(), 2049UL)
  ignore(table.parse("3 0 0:1 / /proc rw - proc proc rw\n"))
  assert_true(table.classify("ext4") is Absent)
  assert_true(table.classify("proc") is Mounted)
  assert_true(table.classify("") is Absent)
}

///|
test "fdinfo requires a decimal mount ID even when the entry has no inode" {
  for text in ["ino: 123", "mnt_id:\t", "mnt_id: 12x\n", "mnt_id: -1"] {
    try parse_descriptor(text, false) catch {
      Failure(_) => ()
      error => raise error
    } noraise {
      _ => fail("accepted invalid fdinfo")
    }
  }
  assert_eq(parse_descriptor("mnt_id: 91\n", true).inode, None)
}

///|
async test "a descriptor missing from a cached table refreshes the mount snapshot on Linux" {
  guard @async.platform is Linux else { return }
  let table = Table::new()
  ignore(table.parse("0 0 1:2 / / rw - old old rw\n"))
  let entry = file_numbers("/proc", Directory)
  let mount = table.lookup(entry.mount_id)
  assert_eq(mount.kind, "proc")
  assert_true(table.classify("old") is Absent)
}
