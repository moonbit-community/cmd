///|
priv struct Row {
  pid : String
  tid : String
  command : String
  stat : Array[StringView]
  uid : String
  ruid : String
  gid : String
  rgid : String
  rss : String
}

///|
fn terminal(number : StringView) -> String raise {
  let dev = @string.parse_int(number)
  if dev == 0 {
    return "?"
  }
  let major = (dev >> 8) & 4095
  let minor = (dev & 255) | ((dev >> 12) & 0xfff00)
  match major {
    136..<=143 => "pts/\{(major-136)*256+minor}"
    4 if minor < 64 => "tty\{minor}"
    4 => "ttyS\{minor-64}"
    _ => "\{major}:\{minor}"
  }
}

///|
async fn read_row(pid : String, tid : String) -> Row? {
  let path = "/proc/" + tid
  let (stat, status) = (
    @fs.read_text(path + "/stat"),
    @fs.read_text(path + "/status"),
  ) catch {
    @os_error.OsError(NotFound, ..) => return None
    err => raise err
  }
  Some(parse_row(pid, tid, stat, status))
}

///|
fn parse_row(
  pid : String,
  tid : String,
  stat : String,
  status : String,
) -> Row raise Failure {
  guard stat.split_once(" (") is Some((_, rest)) &&
    rest.rev_split_once(") ") is Some((name, tail)) else {
    raise Failure("invalid process stat record")
  }
  let fields = tail.trim().split(" ").collect()
  guard fields.length() >= 39 else {
    raise Failure("incomplete process stat record")
  }
  let mut users = None
  let mut groups = None
  let mut rss = "0"
  for line in status.split("\n") {
    guard line.split_once(":") is Some((label, value)) else { continue }
    match label {
      "Uid" | "Gid" => {
        guard value.trim().split_once("\t") is Some((real, rest)) else {
          continue
        }
        let effective = rest.before("\t").unwrap_or(rest)
        let ids = (real.to_owned(), effective.to_owned())
        if label == "Uid" {
          users = Some(ids)
        } else {
          groups = Some(ids)
        }
      }
      "VmRSS" => {
        let n = value.trim()
        rss = n.before(" ").unwrap_or(n).to_owned()
      }
      _ => ()
    }
  }
  guard users is Some((ruid, uid)) else {
    raise Failure("missing process Uid:")
  }
  guard groups is Some((rgid, gid)) else {
    raise Failure("missing process Gid:")
  }
  let command = String::from_array(
    name.iter().map(c => if c >= ' ' && c <= '~' { c } else { '?' }).collect(),
  )
  { pid, tid, command, stat: fields, uid, ruid, gid, rgid, rss, }
}
