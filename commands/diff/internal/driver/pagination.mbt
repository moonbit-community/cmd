///|
priv enum OutputMode {
  Direct
  Paginated(Array[String])
}

///|
async fn OutputMode::message(self : OutputMode, text : String) -> Unit {
  match self {
    Direct => @stdio.stdout.text.write(text)
    Paginated(messages) => messages.push(text)
  }
}

///|
fn title_width(title : Bytes) -> Int32 {
  let profile = @textwidth.current()
  let mut width = 0
  let mut i = 0
  while i < title.length() {
    let byte = title[i]
    let (ch, size) = profile.next(title[:], i)
    if byte >= b' ' && byte != b'\x7f' {
      width += if profile is CBytes {
        1
      } else {
        @textwidth.cells(ch, fallback=1)
      }
    }
    i += size
  }
  width
}

///|
async fn page_time() -> String {
  let zone = @time_zone.load()
  let date = zone.at_unix(@env.now().reinterpret_as_int64() / 1000L)
  let locale = for key in ["LC_ALL", "LC_TIME", "LANG"] {
    if @env.get_env_var(key) is Some(value) && !value.is_empty() {
      break value
    }
  } nobreak {
    "C"
  }
  let posix = @env.get_env_var("POSIXLY_CORRECT") is Some(_) &&
    locale is ("C" | "POSIX")
  @time_zone.format(
    date,
    if posix {
      "%b %e %H:%M %Y"
    } else {
      "%Y-%m-%d %H:%M"
    },
  )
}

///|
/// GNU pr's one-column defaults give each page five header lines, 56 body
/// lines and five footer lines. Input form feeds finish the current page.
async fn write_pages(body : Bytes, title : String) -> Unit {
  if body.is_empty() {
    return
  }
  let date = page_time()
  let label = @utf8.encode(title)
  let available = 72 - date.length() - title_width(label)
  let mut i = 0
  let mut page = 1
  while i < body.length() {
    let number = "Page " + page.to_string()
    let space = (available - number.length()).max(0)
    @stdio.stdout.text.write(
      "\n\n" +
      date +
      " ".repeat((space / 2).max(1)) +
      title +
      " ".repeat((space - space / 2).max(1)) +
      number +
      "\n\n\n",
    )
    let mut lines = 0
    let mut start = i
    let mut forced = false
    while i < body.length() && lines < 56 {
      let byte = body[i]
      i += 1
      if byte == b'\n' {
        lines += 1
        continue
      }
      if byte == b'\x0c' {
        if start < i - 1 {
          @stdio.stdout.write(body[start:i - 1])
        }
        if i >= 2 && body[i - 2] != b'\n' && i - 1 > start {
          @stdio.stdout.text.write("\n")
          lines += 1
        }
        if i < body.length() && body[i] == b'\n' {
          i += 1
        }
        start = i
        forced = true
        break
      }
    }
    if start < i {
      @stdio.stdout.write(body[start:i])
      if body[i - 1] != b'\n' {
        @stdio.stdout.text.write("\n")
        lines += 1
      }
    }
    @stdio.stdout.text.write("\n".repeat(61 - lines))
    if !forced && lines == 56 && i < body.length() && body[i] == b'\x0c' {
      i += 1
      if i < body.length() && body[i] == b'\n' {
        i += 1
      }
    }
    page += 1
  }
}

///|
async fn DiffSettings::write_patch(
  self : DiffSettings,
  task : Comparison,
  body : Bytes,
) -> Unit {
  if self.output is Direct && task.origin is Operands {
    @stdio.stdout.write(body)
    return
  }
  let title = self.command +
    " " +
    @quoting.c_name(self.labels.get(0).unwrap_or(task.left.name)) +
    " " +
    @quoting.c_name(self.labels.get(1).unwrap_or(task.right.name))
  match self.output {
    Paginated(_) => write_pages(body, title)
    Direct => {
      @stdio.stdout.text.write(title + "\n")
      @stdio.stdout.write(body)
    }
  }
}
