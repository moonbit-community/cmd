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
pub(all) enum UnitSize {
  Fixed(Int64)
  Labelled(Int64, String)
  Human(Int64)
}

///|
fn size_argument(raw : String, option : String) -> (UInt64, String) raise {
  let text = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let digits = if text is ['+' | '-', .. rest] { rest } else { text }
  let (radix, start) = match digits {
    ['0', 'x' | 'X', '0'..<='9' | 'a'..<='f' | 'A'..<='F', ..] => (16, 2)
    ['0', ..] => (8, 0)
    _ => (10, 0)
  }
  let mut i = start
  let mut number = 0UL
  while i < digits.length() {
    let value = match digits[i] {
      '0'..<='9' as c => c.to_int() - 48
      'a'..<='f' as c => c.to_int() - 87
      'A'..<='F' as c => c.to_int() - 55
      _ => break
    }
    if value >= radix {
      break
    }
    let d = value.to_uint64()
    let base = radix.to_uint64()
    guard number <= (0xffffffffffffffffUL - d) / base else {
      raise Failure("\{option} argument '\{raw}' too large")
    }
    number = number * base + d
    i += 1
  }
  let implicit = i == start
  let suffix = digits[i:]
  if suffix.is_empty() {
    guard !implicit else {
      raise Failure("invalid \{option} argument '\{raw}'")
    }
    return (number, "")
  }
  let power = match suffix[0] {
    'k' | 'K' => 1
    'm' | 'M' => 2
    'G' => 3
    'T' => 4
    'P' => 5
    'E' => 6
    'Z' | 'Y' | 'R' | 'Q' => 7
    _ => {
      let reason = if implicit { "invalid" } else { "invalid suffix in" }
      raise Failure("\{reason} \{option} argument '\{raw}'")
    }
  }
  let base = match suffix[1:] {
    "B" => 1000UL
    "" | "iB" => 1024UL
    _ => raise Failure("invalid suffix in \{option} argument '\{raw}'")
  }
  if implicit {
    number = 1UL
  }
  for _ in 0..<power {
    guard number <= 0xffffffffffffffffUL / base else {
      raise Failure("\{option} argument '\{raw}' too large")
    }
    number *= base
  }
  let label = if implicit {
    (if power == 1 && base == 1000UL {
      "k"
    } else {
      " KMGTPEZ"[power:power + 1].to_owned()
    }) +
    suffix[1:].to_owned()
  } else {
    ""
  }
  (number, label)
}

///|
pub fn output_unit(text : String) -> UnitSize raise {
  if !text.is_empty() && "human-readable".has_prefix(text) {
    return Human(1024L)
  }
  if !text.is_empty() && "si".has_prefix(text) {
    return Human(1000L)
  }
  let (n, label) = size_argument(text, "-B")
  guard n != 0UL &&
    n <= @int64.MAX_VALUE.reinterpret_as_uint64() &&
    !text.trim_start().has_prefix("-") else {
    raise Failure("invalid -B argument '\{text}'")
  }
  if label == "" {
    Fixed(n.reinterpret_as_int64())
  } else {
    Labelled(n.reinterpret_as_int64(), label)
  }
}

///|
pub fn threshold(text : String) -> Int64 raise {
  let (n, _) = size_argument(text, "-t")
  let negative = text.trim_start().has_prefix("-")
  if negative && n == 0UL {
    raise Failure("invalid --threshold argument '-0'")
  }
  guard n <=
    @int64.MAX_VALUE.reinterpret_as_uint64() +
    (if negative { 1UL } else { 0UL }) else {
    raise Failure("-t argument '\{text}' too large")
  }
  if negative {
    -n.reinterpret_as_int64()
  } else {
    n.reinterpret_as_int64()
  }
}

///|
pub fn UnitSize::format(
  self : UnitSize,
  value : Int64,
  inodes~ : Bool,
) -> String {
  let base = match self {
    Human(base) => base
    Fixed(unit) =>
      return blocks(value, if inodes { 1L } else { unit }).to_string()
    Labelled(unit, label) =>
      return if inodes {
        value.to_string() + (if label.has_suffix("B") { "B" } else { "" })
      } else {
        blocks(value, unit).to_string() + label
      }
  }
  if value < base {
    return value.to_string()
  }
  let mut unit = base
  let mut power = 1
  while blocks(value, unit) >= base && unit <= @int64.MAX_VALUE / base {
    unit *= base
    power += 1
  }
  let suffix = if power == 1 && base == 1000L {
    "k"
  } else {
    " KMGTPE"[power:power + 1].to_owned()
  }
  if value / unit < 10L {
    let rest = (value % unit).reinterpret_as_uint64() * 10UL
    let divisor = unit.reinterpret_as_uint64()
    let tenth = (rest / divisor +
    (if rest % divisor == 0UL { 0UL } else { 1UL })).reinterpret_as_int64()
    let rounded = value / unit * 10L + tenth
    if rounded < 100L {
      return "\{rounded / 10L}.\{rounded % 10L}\{suffix}"
    }
  }
  blocks(value, unit).to_string() + suffix
}

///|
pub fn blocks(bytes : Int64, unit : Int64) -> Int64 {
  bytes / unit + (if bytes % unit == 0L { 0L } else { 1L })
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
  let seen : Array[@xfs.FileIdentity] = []
  let ancestors : Array[@xfs.FileIdentity] = []
  let empty : Total = { size: 0L, latest: None, }
  let mut grand_total = empty
  async fn visit(path : String, depth : Int64) -> (Total, Bool) {
    if !exclude.is_empty() && excluded(exclude, path) {
      return (empty, false)
    }
    let is_operand = depth == 0L
    let follow = links is Logical || (is_operand && links is Arguments)
    let (kind, own, identity) = try {
      let kind = @fs.kind(path, follow_symlink=follow)
      if windows &&
        !one_file_system &&
        kind is Directory &&
        (!count_links || follow) {
        raise Failure("Windows directory traversal requires -l without -L")
      }
      let track_names = !count_links &&
        (
          operands.length() > 1 ||
          (!one_file_system && (kind is Directory || !is_operand))
        )
      let track_ancestors = !one_file_system && follow && kind is Directory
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
      (kind, Total::{ size: own, latest, }, identity)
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
      if one_file_system {
        // GNU compares the device of every included child, even a mounted file.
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
        let (subtotal, directory) = visit(prefix + name, depth + 1L)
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
    ignore(visit(path, 0L))
  }
  grand_total
}
