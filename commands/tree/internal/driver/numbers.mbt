///|
priv struct FileNumbers {
  inode : Int64?
  device : UInt64?
}

///|
let no_numbers : FileNumbers = { inode: None, device: None, }

///|
/// tree 2.2.1 uses zero for synthetic entries and for the root of JSON
/// and XML output, even when the operand is a real file.
fn TreeOptions::zero_numbers(self : TreeOptions) -> FileNumbers {
  {
    inode: if self.inodes {
      Some(0L)
    } else {
      None
    },
    device: if self.device {
      Some(0UL)
    } else {
      None
    },
  }
}

///|
async fn TreeOptions::entry_numbers(
  self : TreeOptions,
  path : String,
  kind : @fs.FileKind,
  root~ : Bool,
  descend~ : Bool = false,
) -> (FileNumbers, UInt64?) raise TreeError {
  let structured = self.format is (Json | Xml)
  let header = root && structured
  let compare = self.one_file_system && descend
  guard compare || ((self.inodes || self.device) && !header) else {
    return (if header { self.zero_numbers() } else { no_numbers }, None)
  }
  guard @async.platform is Linux else {
    raise TreeError("filesystem numbers require Linux procfs")
  }
  // Structured output describes the referent of a nested link. Text and
  // HTML describe the physical entry, including for dangling links.
  let lookup = if structured && !root && kind == SymLink {
    @fs.kind(path, follow_symlink=true) catch {
      // tree clears the target stat record when a link cannot be resolved.
      @os_error.OsError(_, ..) => return (self.zero_numbers(), None)
      _ => raise TreeError("cannot follow '\{path}' for filesystem numbers")
    }
  } else {
    kind
  }
  let numbers = @mountinfo.file_numbers(path, lookup) catch {
    _ => raise TreeError("cannot read Linux fdinfo for '\{path}'")
  }
  let device = if compare || self.device {
    let mount = self.mounts.lookup(numbers.mount_id) catch {
      _ => raise TreeError("cannot read Linux mount information for '\{path}'")
    }
    Some(mount.device())
  } else {
    None
  }
  if header {
    return (self.zero_numbers(), device)
  }
  let inode = if self.inodes {
    guard numbers.inode is Some(inode) else {
      raise TreeError("inode unavailable for '\{path}'")
    }
    Some(inode.reinterpret_as_int64())
  } else {
    None
  }
  ({ inode, device: if self.device { device } else { None }, }, device)
}
