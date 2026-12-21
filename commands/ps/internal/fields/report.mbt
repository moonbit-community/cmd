///|
priv struct Column {
  key : String
  heading : String
  width : Int32
  left : Bool
}

///|
fn columns(pid_width : Int32) -> Map[String, (String, Int32, Bool)] {
  {
    "pid": ("PID", pid_width, false),
    "tid": ("TID", pid_width, false),
    "lwp": ("LWP", pid_width, false),
    "ppid": ("PPID", pid_width, false),
    "pgid": ("PGID", pid_width, false),
    "sid": ("SID", pid_width, false),
    "tpgid": ("TPGID", pid_width, false),
    "ni": ("NI", 3, false),
    "nlwp": ("NLWP", 4, false),
    "s": ("S", 1, true),
    "comm": ("COMMAND", 15, true),
    "uid": ("UID", 5, false),
    "gid": ("GID", 5, false),
    "ruid": ("RUID", 5, false),
    "rgid": ("RGID", 5, false),
    "user": ("USER", 8, true),
    "group": ("GROUP", 8, true),
    "tty": ("TT", 8, true),
    "time": ("TIME", 8, false),
    "rss": ("RSS", 5, false),
    "vsz": ("VSZ", 6, false),
    "psr": ("PSR", 3, false),
    "pri": ("PRI", 3, false),
  }
}

///|
pub fn names() -> String {
  let out = StringBuilder()
  for key, (heading, _, _) in columns(5) {
    out.write_string(key.pad_end(12, ' ') + " " + heading + "\n")
  }
  out.to_string()
}

///|
fn normalize(name : String) -> String {
  match name {
    "pgrp" => "pgid"
    "sess" | "session" => "sid"
    "nice" => "ni"
    "thcount" => "nlwp"
    "state" => "s"
    "ucmd" | "ucomm" => "comm"
    "euid" => "uid"
    "egid" => "gid"
    "euser" => "user"
    "egroup" => "group"
    "spid" => "tid"
    "tt" => "tty"
    "cputime" => "time"
    _ => name
  }
}

///|
priv struct Accounts {
  cumulative : Bool
  users : Map[String, String]
  groups : Map[String, String]
}

///|
async fn accounts(path : String) -> Map[String, String] {
  let result : Map[String, String] = Map([])
  for line in @fs.read_lines(path) {
    if line.split(":").collect() is [name, _, id, ..] &&
      !result.contains(id.to_owned()) {
      result[id.to_owned()] = name.to_owned()
    }
  }
  result
}

///|
fn Row::field(self : Row, key : String, db : Accounts) -> String raise {
  let stat = self.stat
  match key {
    "pid" => self.pid
    "tid" | "lwp" => self.tid
    "ppid" => stat[1].to_owned()
    "pgid" => stat[2].to_owned()
    "sid" => stat[3].to_owned()
    "tpgid" => stat[5].to_owned()
    "ni" => if stat[38] is ("0" | "3") { stat[16].to_owned() } else { "-" }
    "nlwp" => stat[17].to_owned()
    "s" => stat[0].to_owned()
    "comm" => self.command
    "tty" => terminal(stat[4])
    "uid" => self.uid
    "ruid" => self.ruid
    "gid" => self.gid
    "rgid" => self.rgid
    "user" => db.users.get(self.uid).unwrap_or(self.uid)
    "group" => db.groups.get(self.gid).unwrap_or(self.gid)
    "psr" => stat[36].to_owned()
    "vsz" => (@string.parse_int64(stat[20]) / 1024L).to_string()
    "rss" => self.rss
    "pri" => (39 - @string.parse_int(stat[15])).to_string()
    "time" => {
      let seconds = (
          @string.parse_int64(stat[11]) +
          @string.parse_int64(stat[12]) +
          (if db.cumulative {
            @string.parse_int64(stat[13]) + @string.parse_int64(stat[14])
          } else {
            0L
          })
        ) /
        100L
      [seconds / 3600L, seconds / 60L % 60L, seconds % 60L]
      .map(x => x.to_string().pad_start(2, '0'))
      .join(":")
    }
    _ => raise Failure("unsupported output field: " + key)
  }
}

///|
fn parts(values : Array[String]) -> Array[String] {
  values
  .iter()
  .flat_map(v => v.replace_all(old=" ", new=",").split(","))
  .filter(v => !v.is_empty())
  .map(StringView::to_owned)
  .collect()
}

///|
fn positive(value : String) -> Int32 raise {
  let n = @string.parse_int(value)
  guard n > 0 else { raise Failure("expected a positive number: " + value) }
  n
}

///|
fn Column::render(self : Column, value : String, last : Bool) -> String {
  if self.left {
    if last {
      value
    } else {
      value[:self.width].to_owned().pad_end(self.width, ' ')
    }
  } else {
    value.pad_start(self.width, ' ')
  }
}

///|
fn selection(
  parsed : @args.ParsedArgs,
  available : Map[String, (String, Int32, Bool)],
) -> Array[Column] raise Failure {
  let formats = parts(parsed.values("format"))
  if formats.is_empty() {
    let long = parsed.contains("long")
    let full = parsed.contains("full") || parsed.contains("extended")
    if long {
      formats.append(["s", "uid"])
    } else if full {
      formats.push("user=UID")
    }
    formats.push("pid")
    if parsed.contains("threads") {
      formats.push("lwp")
    }
    if full || long {
      formats.push("ppid")
    }
    if parsed.contains("jobs") {
      formats.append(["pgid", "sid"])
    }
    if long {
      formats.append(["pri", "ni"])
    }
    if long || parsed.contains("extended") {
      formats.append(["vsz", "rss"])
    }
    if parsed.contains("processor") || parsed.contains("extended") {
      formats.push("psr")
    }
    formats.append(parts(parsed.values("extra")))
    formats.append(["tty=TTY", "time", "comm=CMD"])
  }
  let selected : Array[Column] = []
  for format in formats {
    let (key, title) = match format.split_once("=") {
      Some((k, t)) => (normalize(k.to_owned()), Some(t.to_owned()))
      None => (normalize(format), None)
    }
    guard available.get(key) is Some((label, width, left)) else {
      raise Failure("unsupported output field: " + key)
    }
    let heading = title.unwrap_or(label)
    selected.push({ key, heading, width: width.max(heading.length()), left, })
  }
  selected
}

///|
fn sorted(
  rows : Array[Row],
  keys : Array[(String, Bool)],
  db : Accounts,
) -> Array[Row] raise {
  if keys.is_empty() || rows.length() < 2 {
    return rows
  }
  let values = rows.map(row => {
    keys.map(k => {
      let text = row.field(k.0, db)
      let number = Some(@string.parse_int64(text)) catch { _ => None }
      (text, number)
    })
  })
  let order = [ for i in 0..<rows.length() => i ]
  order.sort_by((a, b) => {
    for i, (_, reverse) in keys {
      let (left, x) = values[a][i]
      let (right, y) = values[b][i]
      let cmp = match (x, y) {
        (Some(n), Some(m)) => n.compare(m)
        _ => left.lexical_compare(right)
      }
      if cmp != 0 {
        return if reverse { -cmp } else { cmp }
      }
    }
    a.compare(b)
  })
  order.map(i => rows[i])
}

///|
pub async fn rows(
  parsed : @args.ParsedArgs,
  bsd_all~ : Bool,
  bsd_no_tty~ : Bool,
  running~ : Bool,
) -> (String, Bool) {
  let quick = parsed.contains("quick-pid")
  let requested : Set[String] = Set([])
  for s in parts(parsed.values(if quick { "quick-pid" } else { "pid" })) {
    requested.insert(positive(s).to_string())
  }
  let filters : Map[String, Set[String]] = Map([])
  for
    (name, key) in [
      ("command", "comm"),
      ("ppid", "ppid"),
      ("session", "sid"),
      ("user", "uid"),
      ("real-user", "ruid"),
      ("group", "gid"),
      ("real-group", "rgid"),
      ("terminal", "tty"),
    ] {
    if parsed.contains(name) {
      filters[key] = Set::from_array(parts(parsed.values(name)))
    }
  }
  let all = parsed.contains("all") || (bsd_all && bsd_no_tty)
  let inverse = parsed.contains("deselect")
  let scan = all ||
    inverse ||
    !filters.is_empty() ||
    parsed.contains("attached") ||
    parsed.contains("nonleaders") ||
    bsd_all ||
    bsd_no_tty
  if quick && (scan || parsed.contains("pid") || parsed.contains("sort")) {
    raise Failure(
      "quick PID selection cannot be combined with other selection or sorting",
    )
  }
  let show_threads = parsed.contains("threads")
  if show_threads && parsed.contains("forest") {
    raise Failure("cannot combine thread and forest listings")
  }
  let available = columns(
    @fs.read_text("/proc/sys/kernel/pid_max").trim().length().max(5),
  )
  let selected = selection(parsed, available)
  let sorts = parts(parsed.values("sort"))
  if !quick && sorts.is_empty() {
    sorts.push("pid")
  }
  let keys = sorts.map(s => {
    let key = normalize(s.trim_start(chars="+-").to_owned())
    guard available.contains(key) else {
      raise Failure("unsupported sort field: " + key)
    }
    (key, s.has_prefix("-"))
  })
  let db : Accounts = {
    cumulative: parsed.contains("cumulative"),
    users: if filters.contains("uid") ||
      filters.contains("ruid") ||
      selected.any(c => c.key == "user") ||
      keys.any(k => k.0 == "user") {
      accounts("/etc/passwd")
    } else {
      Map([])
    },
    groups: if filters.contains("gid") ||
      filters.contains("rgid") ||
      selected.any(c => c.key == "group") ||
      keys.any(k => k.0 == "group") {
      accounts("/etc/group")
    } else {
      Map([])
    },
  }
  let default_selection = !scan && requested.is_empty()
  let me = if default_selection || bsd_all || bsd_no_tty {
    read_row("self", "self")
  } else {
    None
  }
  let candidates = if scan || default_selection {
    @fs.readdir("/proc").filter(s => s.iter().all(c => c is ('0'..<='9')))
  } else {
    requested.to_array()
  }
  let rows : Array[Row] = []
  let nonleaders = parsed.contains("nonleaders")
  let attached_only = parsed.contains("attached")
  for pid in candidates {
    let tids = if show_threads {
      @fs.readdir("/proc/" + pid + "/task") catch {
        @os_error.OsError(NotFound, ..) => continue
        error => raise error
      }
    } else {
      [pid]
    }
    for tid in tids {
      guard read_row(pid, tid) is Some(row) else { continue }
      let leader = row.stat[3] == pid[:]
      let attached = row.stat[4] != "0"
      let mut matches = all ||
        requested.contains(pid) ||
        (nonleaders && !leader) ||
        (attached_only && !leader && attached)
      if me is Some(current) {
        if default_selection {
          matches = row.uid == current.uid && row.stat[4] == current.stat[4]
        }
        if (bsd_all && attached) || (bsd_no_tty && row.uid == current.uid) {
          matches = true
        }
      }
      for key, values in filters {
        let id = row.field(key, db)
        let name = match key {
          "uid" | "ruid" => db.users.get(id)
          "gid" | "rgid" => db.groups.get(id)
          _ => None
        }
        if values.contains(id) || (name is Some(n) && values.contains(n)) {
          matches = true
        }
      }
      if matches != inverse && (!running || row.stat[0] is ("R" | "D")) {
        rows.push(row)
      }
    }
  }
  report(parsed, selected, sorted(rows, keys, db), db)
}

///|
fn report(
  parsed : @args.ParsedArgs,
  selected : Array[Column],
  rows : Array[Row],
  db : Accounts,
) -> (String, Bool) raise {
  let width = parsed
    .last_value("width")
    .map(positive)
    .unwrap_or(if parsed.contains("wide") { 132 } else { 2147483647 })
  let height = parsed.last_value("rows").map(positive).unwrap_or(24)
  let out = StringBuilder()
  fn emit(cells : Array[String]) {
    let line = StringBuilder()
    for i, cell in cells {
      if i > 0 {
        line.write_char(' ')
      }
      line.write_string(selected[i].render(cell, i + 1 == cells.length()))
    }
    out.write_stringview(line.to_string()[:width])
    out.write_char('\n')
  }
  let heading = selected.map(c => c.heading)
  let headers = !parsed.contains("no-headers") && heading.any(s => s != "")
  if headers {
    emit(heading)
  }
  let forest = parsed.contains("forest")
  let by_parent : Map[String, Array[Row]] = Map([])
  let active : Set[String] = Set([])
  if forest {
    for row in rows {
      let ppid = row.stat[1].to_owned()
      by_parent.get_or_init(ppid, () => []).push(row)
      active.insert(row.pid)
    }
  }
  let numeric = parsed.contains("numeric")
  let repeat_headers = headers && parsed.contains("headers")
  let mut count = 0
  fn render(row : Row, depth : Int32) -> Unit raise {
    if forest && !active.remove_and_check(row.pid) {
      return
    }
    if repeat_headers && count > 0 && count % (height - 1).max(1) == 0 {
      emit(heading)
    }
    emit(
      selected.map(c => {
        if c.key == "comm" && depth > 0 {
          return "    ".repeat(depth - 1) + " \\_ " + row.command
        }
        if numeric && c.key == "user" {
          return row.uid
        }
        if numeric && c.key == "group" {
          return row.gid
        }
        row.field(c.key, db)
      }),
    )
    count += 1
    if forest {
      for child in by_parent.get(row.pid).unwrap_or([]) {
        render(child, depth + 1)
      }
    }
  }
  for row in rows {
    if !forest || !active.contains(row.stat[1].to_owned()) {
      render(row, 0)
    }
  }
  (out.to_string(), count > 0)
}
