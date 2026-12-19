///|
priv struct Mount {
  id : String
  parent : String
  device : String
  target : String
  source : String
  kind : String
}

///|
pub(all) enum Column {
  Source
  Type
  Target
  File
}

///|
pub fn columns(text : String) -> Array[Column] raise {
  let fields = []
  let seen : Set[String] = Set([])
  for part in text.split(",") {
    let name = part.to_owned()
    guard !seen.contains(name) else {
      raise Failure("duplicate output column: " + name)
    }
    seen.insert(name)
    fields.push(
      match name {
        "source" => Source
        "fstype" => Type
        "target" => Target
        "file" => File
        _ => raise Failure("unsupported output column: " + name)
      },
    )
  }
  fields
}

///|
fn unescape(text : StringView) -> String {
  text
  .replace_all(old="\\040", new=" ")
  .replace_all(old="\\011", new="\t")
  .replace_all(old="\\012", new="\n")
  .replace_all(old="\\134", new="\\")
  .to_owned()
}

///|
fn parse(text : String) -> Array[Mount] raise {
  let mounts = []
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    let parts = line.split(" ").collect()
    guard parts.length() >= 10 else {
      raise Failure("invalid mountinfo record")
    }
    let mut i = 6
    while i < parts.length() && parts[i] != "-" {
      i += 1
    }
    guard i + 3 < parts.length() else {
      raise Failure("incomplete mountinfo record")
    }
    mounts.push({
      id: parts[0].to_owned(),
      parent: parts[1].to_owned(),
      device: parts[2].to_owned(),
      target: unescape(parts[4]),
      source: unescape(parts[i + 2]),
      kind: unescape(parts[i + 1]),
    })
  }
  mounts
}

///|
fn Mount::covers(self : Mount, path : String) -> Bool {
  self.target == "/" ||
  self.target == path ||
  (path.has_prefix(self.target) && path.get(self.target.length()) == Some('/'))
}

///|
fn locate(mounts : ArrayView[Mount], path : String) -> Mount raise {
  let roots = mounts.iter().filter(m => m.target == "/")
  guard roots.next() is Some(root) && roots.next() is None else {
    raise Failure("ambiguous or missing root mount")
  }
  let mut current = root
  let visited : Set[String] = Set([])
  while !visited.contains(current.id) {
    visited.insert(current.id)
    let mut next : Mount? = None
    for mount in mounts {
      if mount.parent != current.id ||
        mount.id == current.id ||
        !mount.covers(path) {
        continue
      }
      match next {
        Some(previous) if previous.target == mount.target =>
          raise Failure("ambiguous stacked mount")
        Some(previous) if previous.target.length() <= mount.target.length() =>
          ()
        _ => next = Some(mount)
      }
    }
    match next {
      Some(child) => current = child
      None => return current
    }
  }
  raise Failure("cyclic mountinfo record")
}

///|
fn Mount::dummy(self : Mount) -> Bool {
  match self.kind {
    "autofs"
    | "proc"
    | "subfs"
    | "debugfs"
    | "devpts"
    | "fusectl"
    | "fuse.portal"
    | "mqueue"
    | "rpc_pipefs"
    | "sysfs"
    | "devfs"
    | "kernfs" => true
    _ => false
  }
}

///|
fn display_mount(mounts : ArrayView[Mount], path : String) -> Mount raise {
  let visible = locate(mounts, path)
  if !visible.dummy() {
    return visible
  }
  // GNU df first prefers a real filesystem on the path. If its device
  // differs, it selects the last visible mount with the operand's device.
  let mut best : Mount? = None
  for mount in mounts {
    guard mount.covers(path) else { continue }
    if best is Some(previous) &&
      (
        (!previous.dummy() && mount.dummy()) ||
        previous.target.length() > mount.target.length()
      ) {
      continue
    }
    best = Some(mount)
  }
  if best is Some(preferred) && preferred.device == visible.device {
    return visible
  }
  let mut chosen = visible
  for mount in mounts {
    if mount.device == visible.device &&
      (chosen.dummy() || !mount.dummy()) &&
      locate(mounts, mount.target).device == visible.device {
      chosen = mount
    }
  }
  chosen
}

///|
pub async fn table(
  fields : ArrayView[Column],
  paths : ArrayView[String],
  included~ : Array[String],
  exclude~ : Array[String],
  all~ : Bool,
  local_only~ : Bool,
  total~ : Bool,
) -> String {
  guard @async.platform is Linux else {
    raise Failure("mount information requires Linux procfs")
  }
  let mounts = parse(@fs.read_text("/proc/self/mountinfo"))
  let header = fields.map(field => {
    match field {
      Source => "Filesystem"
      Type => "Type"
      Target => "Mounted on"
      File => "File"
    }
  })
  let widths = header.map(label => label.length())
  for i, field in fields {
    if field is Source {
      widths[i] = 14
    }
  }
  let rows = [header]
  fn add(mount : Mount, path : String) -> Unit raise {
    if (!included.is_empty() && !included.contains(mount.kind)) ||
      exclude.contains(mount.kind) ||
      (
        local_only &&
        (
          mount.source.contains(":") ||
          mount.source.has_prefix("//") ||
          mount.kind is ("nfs" | "nfs4" | "cifs" | "smb3")
        )
      ) {
      return
    }
    let row = fields.map(field => {
      match field {
        Source => mount.source
        Type => mount.kind
        Target => mount.target
        File => path
      }
    })
    for i, cell in row {
      guard cell.iter().all(ch => ch >= ' ' && ch <= '~') else {
        raise Failure("mount display requires printable ASCII")
      }
      widths[i] = widths[i].max(cell.length())
    }
    rows.push(row)
  }
  if paths.is_empty() {
    let seen : Set[String] = Set([])
    for mount in mounts {
      if !all {
        if mount.dummy() || seen.contains(mount.device) {
          continue
        }
        seen.insert(mount.device)
      }
      add(mount, "-")
    }
  } else {
    for path in paths {
      add(display_mount(mounts, @fs.realpath(path)), path)
    }
  }
  guard rows.length() > 1 else { raise Failure("no file systems processed") }
  if total {
    let has_source = fields.any(field => field is Source)
    rows.push(
      fields.map(field => {
        match field {
          Source => "total"
          Target if !has_source => "total"
          _ => "-"
        }
      }),
    )
  }
  let output = StringBuilder()
  for row in rows {
    for i, cell in row {
      output.write_string(cell)
      if i + 1 < row.length() {
        output.write_string(" ".repeat(widths[i] + 1 - cell.length()))
      }
    }
    output.write_char('\n')
  }
  output.to_string()
}
