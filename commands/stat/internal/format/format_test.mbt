///|
test "stat reports invalid format directives before looking up operands" {
  for text in ["%a", "%03", "%99999999999999s"] {
    try @format.parse(text) catch {
      _ => ()
    } noraise {
      _ => fail("invalid stat format accepted")
    }
  }
  assert_eq(@format.parse("%n:%% %s").length(), 5)
}

///|
async test "stat formats the filesystem device separately from the special-file device" {
  guard @async.platform is Linux else { return }
  let mounts = @mountinfo.Table::new()
  let entry = @mountinfo.file_numbers("/proc", Directory)
  let mount = mounts.lookup(entry.mount_id)
  let output = @format.render(
    @format.parse("%d %D %Hd:%Ld %r"),
    "/proc",
    mounts~,
    follow=false,
    warn=message => fail(message),
  )
  let device = mount.device()
  assert_eq(
    output,
    @utf8.encode(
      "\{device} \{device.to_string(radix=16)} \{mount.major}:\{mount.minor} 0",
    ),
  )
}
