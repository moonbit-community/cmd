///|
pub fn parse_depth(text : String) -> Int64 raise {
  let s = text.trim_start(chars=" \t\n\r\u000b\u000c")
  let digits = match s {
    ['+' | '-', .. rest] => rest
    _ => s
  }
  guard !digits.is_empty() && !digits.contains("_") else {
    raise Failure("invalid depth")
  }
  let radix = match digits {
    ['0', 'x' | 'X', ..] => 16
    ['0', 'b' | 'B', ..] => 2
    ['0', 'o' | 'O', ..] => raise Failure("invalid depth")
    ['0', ..] => 8
    _ => 10
  }
  @string.parse_int64(s, radix~)
}

///|
pub fn add(left : Int64, right : Int64) -> Int64 raise {
  guard right <= 9223372036854775807L - left else {
    raise Failure("total size overflow")
  }
  left + right
}

///|
pub(all) struct Total {
  size : Int64
  latest : @fsops.FileTimestamp?
}

///|
fn Total::plus(self : Total, other : Total) -> Total raise {
  let latest = match (self.latest, other.latest) {
    (Some(a), Some(b)) =>
      Some(if @fsops.compare_timestamps(a, b) < 0 { b } else { a })
    (Some(a), None) => Some(a)
    (None, time) => time
  }
  { size: add(self.size, other.size), latest, }
}

///|
pub(all) enum Detail {
  Directories
  All
  Summary
}

///|
pub(all) enum Links {
  Physical
  Arguments
  Logical
}

///|
pub(all) suberror WalkError {
  UnreadableDirectory
  DeviceIdUnavailable
}

///|
priv enum Boundary {
  Unrestricted
  SameDevice(@mountinfo.Table)
  OperandsOnly
}

///|
pub async fn measure(
  operands : ArrayView[String],
  detail~ : Detail,
  max_depth~ : Int64 = @int64.MAX_VALUE,
  links~ : Links,
  separate_dirs~ : Bool = false,
  one_file_system~ : Bool = false,
  exclude~ : @fswalk.Exclusions = @fswalk.Exclusions::new(),
  count_links~ : Bool,
  inodes~ : Bool,
  time? : @fsops.TimestampKind,
  emit~ : async (String, Total) -> Unit,
  report~ : async (String, Error) -> Unit,
) -> Total {
  let windows = @platform.is_windows()
  if windows && !count_links && operands.length() > 1 {
    raise Failure("multiple operands on Windows require -l to count each name")
  }
  let boundary : Boundary = if !one_file_system {
    Unrestricted
  } else if @async.platform is Linux {
    SameDevice(@mountinfo.Table::new())
  } else {
    OperandsOnly
  }
  let can_descend = !(boundary is OperandsOnly)
  let seen : Array[@xfs.FileIdentity] = []
  let ancestors : Array[@xfs.FileIdentity] = []
  let empty : Total = { size: 0L, latest: None, }
  let mut grand_total = empty
  async fn visit(
    path : String,
    depth : Int64,
    root_device : UInt64?,
  ) -> (Total, Bool) {
    if !exclude.is_empty() && excluded(exclude, path) {
      return (empty, false)
    }
    let is_operand = depth == 0L
    let follow = links is Logical || (is_operand && links is Arguments)
    let (kind, own, identity, device) = try {
      let kind = @fs.kind(path, follow_symlink=follow)
      if windows && can_descend && kind is Directory && (!count_links || follow) {
        raise Failure("Windows directory traversal requires -l without -L")
      }
      let device = if boundary is SameDevice(mounts) &&
        (!is_operand || kind is Directory) {
        // A mounted file can cross devices just as a directory can.
        let current = try {
          let numbers = @mountinfo.file_numbers(path, kind)
          mounts.lookup(numbers.mount_id).device()
        } catch {
          _ => raise DeviceIdUnavailable
        }
        if root_device is Some(root) && current != root {
          return (empty, kind is Directory)
        }
        Some(current)
      } else {
        None
      }
      let track_names = !count_links &&
        (
          operands.length() > 1 ||
          (can_descend && (kind is Directory || !is_operand))
        )
      let track_ancestors = can_descend && follow && kind is Directory
      let identity = if track_names || track_ancestors {
        guard @xfs.identity(path, follow_symlink=follow) is Some(id) else {
          raise Failure("file identity unavailable")
        }
        if (!count_links && seen.contains(id)) ||
          (kind is Directory && ancestors.contains(id)) {
          return (empty, kind is Directory)
        }
        Some(id)
      } else {
        None
      }
      let own = if inodes {
        1L
      } else if kind is Regular || kind is SymLink {
        @fs.file_size(if follow { @fs.realpath(path) } else { path })
      } else {
        // GNU du counts only entries with a usable POSIX st_size.
        0L
      }
      let latest = match time {
        Some(field) =>
          Some(@fsops.read_file_timestamp(path, field, follow_symlink=follow))
        None => None
      }
      (kind, Total::{ size: own, latest, }, identity, device)
    } catch {
      error => {
        report(path, error)
        return (empty, false)
      }
    }
    let children = if kind is Directory {
      let names = @fs.readdir(path, include_hidden=true) catch {
        @os_error.OsError(AccessDenied, ..) => {
          report(path, UnreadableDirectory)
          []
        }
        error => {
          report(path, error)
          []
        }
      }
      let prefix = if path.has_suffix("/") { path } else { path + "/" }
      if !can_descend {
        if !names.is_empty() &&
          (
            exclude.is_empty() ||
            names.any(name => !excluded(exclude, prefix + name))
          ) {
          report(path, DeviceIdUnavailable)
          return (empty, true)
        }
        None
      } else {
        Some((prefix, names))
      }
    } else {
      None
    }
    if !count_links && identity is Some(id) {
      seen.push(id)
    }
    let mut size = own
    grand_total = grand_total.plus(own)
    if children is Some((prefix, names)) {
      if follow && identity is Some(id) {
        ancestors.push(id)
      }
      for name in names {
        let (subtotal, directory) = visit(prefix + name, depth + 1L, device)
        if !(separate_dirs && directory) {
          size = size.plus(subtotal)
        }
      }
      if follow && identity is Some(_) {
        ignore(ancestors.pop())
      }
    }
    if is_operand ||
      (
        depth <= max_depth &&
        (detail is All || (detail is Directories && kind is Directory))
      ) {
      emit(path, size)
    }
    (size, kind is Directory)
  }
  for path in operands {
    ignore(visit(path, 0L, None))
  }
  grand_total
}
