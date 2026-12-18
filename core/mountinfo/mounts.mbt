///|
pub struct Mount {
  major : UInt32
  minor : UInt32
  kind : String
}

///|
priv struct Snapshot {
  mounts : Map[String, Mount]
  root_type : String?
}

///|
pub struct Table {
  priv mut snapshot : Snapshot?
}

///|
pub fn Table::new() -> Table {
  { snapshot: None, }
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
async fn Table::refresh(self : Table) -> Snapshot {
  self.parse(@fs.read_file("/proc/self/mountinfo").text())
}

///|
fn Table::parse(self : Table, text : String) -> Snapshot raise {
  let mounts : Map[String, Mount] = Map([])
  let mut root_type = None
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    guard line.split_once(" - ") is Some((fields, rest)) &&
      fields.split(" ").take(6).collect() is [id, _, device, _, target, _] &&
      valid_mount_id(id) &&
      rest.split_once(" ") is Some((name, source)) &&
      !name.is_empty() &&
      source.contains(" ") &&
      device.split_once(":") is Some((major, minor)) else {
      raise Failure::Failure("invalid mountinfo record")
    }
    let mount : Mount = {
      major: @string.parse_uint(major, radix=10),
      minor: @string.parse_uint(minor, radix=10),
      kind: name.to_owned(),
    }
    if target == "/" {
      root_type = Some(mount.kind)
    }
    mounts[id.to_owned()] = mount
  }
  // A failed refresh must leave the previous root and its devices together.
  let snapshot = { mounts, root_type, }
  self.snapshot = Some(snapshot)
  snapshot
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
  let snapshot = match self.snapshot {
    Some(snapshot) => snapshot
    None => self.refresh()
  }
  if snapshot.root_type == Some(kind) {
    Root
  } else if snapshot.mounts.values().any(m => m.kind == kind) {
    Mounted
  } else {
    Absent
  }
}

///|
pub async fn Table::lookup(self : Table, id : String) -> Mount {
  if self.snapshot is Some(snapshot) && snapshot.mounts.get(id) is Some(mount) {
    return mount
  }
  // A mount may have appeared after we read the table.
  guard self.refresh().mounts.get(id) is Some(mount) else {
    raise Failure::Failure("unknown mount ID " + id)
  }
  mount
}
