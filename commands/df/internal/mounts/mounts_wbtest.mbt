///|
test "mount traversal follows the visible parent through an overmount" {
  let mounts = parse(
    "1 0 0:1 / / rw - base disk rw\n2 1 0:2 / /a/b rw - old older rw\n3 1 0:3 / /a rw - new newer rw\n4 3 0:4 / /a/c\\040d rw - nested child rw\n",
  )
  assert_eq(locate(mounts, "/a/b/file").source, "newer")
  assert_eq(locate(mounts, "/a/c d/file").source, "child")
  assert_eq(locate(mounts, "/abc").target, "/")
}

///|
test "GNU mount labels select the last visible procfs alias on the same device" {
  let mounts = parse(
    "1 0 0:1 / / rw - ext4 disk rw\n2 1 0:2 / /proc rw - proc proc rw\n3 2 0:2 /bus /proc/bus ro - proc proc ro\n4 2 0:2 /sys /proc/sys ro - proc proc ro\n5 2 0:3 / /proc/masked rw - tmpfs mask rw\n6 2 0:2 /hidden /proc/masked/path ro - proc proc ro\n",
  )
  assert_eq(display_mount(mounts, "/proc").target, "/proc/sys")
  assert_eq(display_mount(mounts, "/proc/version").target, "/proc/sys")
  assert_eq(display_mount(mounts, "/proc/masked").source, "mask")
}
