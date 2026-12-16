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
  guard stat.split_once(" (") is Some((_, rest)) &&
    rest.rev_split_once(") ") is Some((name, tail)) else {
    raise Failure("invalid process stat record")
  }
  let fields = tail.trim().split(" ").collect()
  guard fields.length() >= 39 else {
    raise Failure("incomplete process stat record")
  }
  fn ids(label : String) -> (String, String) raise Failure {
    for line in status.split("\n") {
      if line.strip_prefix(label) is Some(values) &&
        values.trim().split("\t").collect() is [real, effective, ..] {
        return (real.to_owned(), effective.to_owned())
      }
    }
    raise Failure("missing process " + label)
  }
  let (ruid, uid) = ids("Uid:")
  let (rgid, gid) = ids("Gid:")
  let command = String::from_array(
    name.iter().map(c => if c >= ' ' && c <= '~' { c } else { '?' }).collect(),
  )
  let rss = match status.split_once("\nVmRSS:") {
    Some((_, n)) => n.trim_start().split(" ").next().unwrap().to_owned()
    None => "0"
  }
  Some({ pid, tid, command, stat: fields, uid, ruid, gid, rgid, rss, })
}
