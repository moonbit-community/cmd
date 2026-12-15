///|
pub struct Mount {
  major : UInt32
  minor : UInt32
  kind : String
}

///|
pub struct Table {
  priv mut mounts : Map[String, Mount]?
  priv mut root_type : String
}

///|
pub fn Table::new() -> Table {
  { mounts: None, root_type: "", }
}

///|
// Linux dev_t stores the low eight minor bits below the low twelve major
// bits. The remaining minor and major bits occupy the upper two fields.
pub fn Mount::device(self : Mount) -> UInt64 {
  let major = self.major.to_uint64()
  let minor = self.minor.to_uint64()
  ((major & 0xfffUL) << 8) |
  ((major & 0xfffff000UL) << 32) |
  (minor & 0xffUL) |
  ((minor & 0xffffff00UL) << 12)
}

///|
fn Table::parse(self : Table, text : String) -> Map[String, Mount] raise {
  let mounts : Map[String, Mount] = Map([])
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    guard line.split_once(" - ") is Some((fields, rest)) &&
      fields.split(" ").collect() is [id, _, device, _, target, ..] &&
      rest.split_once(" ") is Some((name, _)) &&
      device.split_once(":") is Some((major, minor)) else {
      fail("invalid mountinfo record")
    }
    let mount : Mount = {
      major: @string.parse_uint(major, radix=10),
      minor: @string.parse_uint(minor, radix=10),
      kind: name.to_owned(),
    }
    if target == "/" {
      self.root_type = mount.kind
    }
    mounts[id.to_owned()] = mount
  }
  self.mounts = Some(mounts)
  mounts
}

///|
async fn Table::load(self : Table) -> Map[String, Mount] {
  if self.mounts is Some(mounts) {
    return mounts
  }
  self.parse(@fs.read_file("/proc/self/mountinfo").text())
}

///|
pub(all) enum Presence {
  Root
  Mounted
  Absent
}

///|
/// Locate a filesystem type in the current mount namespace.
pub async fn Table::classify(self : Table, kind : String) -> Presence {
  let mounts = self.load()
  if kind == self.root_type {
    Root
  } else if mounts.values().any(m => m.kind == kind) {
    Mounted
  } else {
    Absent
  }
}

///|
pub async fn Table::lookup(self : Table, id : String) -> Mount {
  if self.load().get(id) is Some(mount) {
    return mount
  }
  // A mount may have appeared after we read the table.
  self.mounts = None
  guard self.load().get(id) is Some(mount) else {
    fail("unknown mount ID " + id)
  }
  mount
}
