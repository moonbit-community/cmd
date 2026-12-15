///|
test "fdinfo retains unsigned inodes only for the entry itself" {
  let text = "pos:\t0\nflags:\t0100000\nmnt_id:\t123\nino:\t18446744073709551615\n"
  let direct = parse_descriptor(text, true)
  assert_eq(direct.mount_id, "123")
  assert_eq(direct.inode, Some(0xffffffffffffffffUL))
  assert_eq(parse_descriptor(text, false).inode, None)
}

///|
test "mountinfo uses the device number across bind mounts and optional fields" {
  let table = Table::new()
  let mounts = table.parse(
    "21 2 8:1 / / rw shared:1 - ext4 /dev/sda1 rw\n" +
    "22 21 8:1 /other /other\\040name rw - ext4 /dev/sda1 rw\n" +
    "23 21 0:291 / /proc rw - proc proc rw\n",
  )
  let root = mounts["21"]
  assert_eq(root.device(), 2049UL)
  assert_eq(mounts["22"].device(), root.device())
  assert_eq(mounts["23"].device(), 0x100023UL)
  assert_eq(mounts["23"].kind, "proc")
  assert_eq(table.root_type, "ext4")
  let high : Mount = { major: 0x1000U, minor: 0x100U, kind: "ext4", }
  assert_eq(high.device(), 0x100000100000UL)
}
