///|
pub(all) enum Layout {
  Line
  Table(wide~ : Bool, low_high~ : Bool, total~ : Bool, committed~ : Bool)
}

///|
/// Render one Linux /proc/meminfo snapshot using the procps-ng 4.0.4 columns.
pub fn report(text : String, scale : Scale, layout : Layout) -> String raise {
  let fields : Map[String, Int64] = Map([])
  for line in text.split("\n") {
    if line.split_once(":") is Some((key, value)) &&
      value.trim().strip_suffix(" kB") is Some(kib) {
      fields[key.to_owned()] = @string.parse_int64(kib)
    }
  }
  let get = key => fields.get(key).unwrap_or(0L)
  let mem = get("MemTotal")
  let free = get("MemFree")
  let available = match get("MemAvailable") {
    value if value > 0L && value <= mem => value
    _ => free
  }
  let used = mem - available
  let buffers = get("Buffers")
  let cache = get("Cached") + get("SReclaimable")
  let swap = get("SwapTotal")
  let swap_free = get("SwapFree")
  let swap_used = (swap - swap_free).max(0L)
  let column = value => scale.format(value).pad_start(11, ' ')
  match layout {
    Line =>
      "SwapUse " +
      column(swap_used) +
      " CachUse " +
      column(buffers + cache) +
      "  MemUse " +
      column(used) +
      " MemFree " +
      column(free) +
      " \n"
    Table(wide~, low_high~, total~, committed~) => {
      let out = StringBuilder()
      out.write_string(
        "               total        used        free      shared ",
      )
      out.write_string(
        if wide {
          "    buffers       cache"
        } else {
          " buff/cache"
        },
      )
      out.write_string("   available\n")
      fn row(label : String, values : Array[Int64]) -> Unit {
        out.write_string(label.pad_end(9, ' '))
        for i, value in values {
          if i != 0 {
            out.write_char(' ')
          }
          out.write_string(column(value))
        }
        out.write_char('\n')
      }
      let memory = [mem, used, free, get("Shmem")]
      if wide {
        memory.push(buffers)
        memory.push(cache)
      } else {
        memory.push(buffers + cache)
      }
      memory.push(available)
      row("Mem:", memory)
      if low_high {
        let (low, low_free) = match get("LowTotal") {
          0L => (mem, free)
          value => (value, get("LowFree"))
        }
        let high = get("HighTotal")
        let high_free = get("HighFree")
        row("Low:", [low, (low - low_free).max(0L), low_free])
        row("High:", [high, (high - high_free).max(0L), high_free])
      }
      row("Swap:", [swap, swap_used, swap_free])
      if total {
        row("Total:", [mem + swap, used + swap_used, free + swap_free])
      }
      if committed {
        let limit = get("CommitLimit")
        let committed_as = get("Committed_AS")
        row("Comm:", [limit, committed_as, limit - committed_as])
      }
      out.to_string()
    }
  }
}
