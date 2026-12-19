///|
fn reject_line(output : StringBuilder, prefix : String, line : Line) -> Unit {
  output.write_string(prefix)
  output.write_string(@bytere.text(line.value))
  if line.terminated {
    output.write_char('\n')
  }
}

///|
fn unified_range(start : Int32, count : Int32) -> String {
  if count == 1 {
    start.to_string()
  } else {
    "\{start},\{count}"
  }
}

///|
fn context_range_text(start : Int32, count : Int32) -> String {
  if count == 0 {
    "0"
  } else if count == 1 {
    start.to_string()
  } else {
    "\{start},\{start + count - 1}"
  }
}

///|
fn reject_header(header : String, strip : Int32?) -> String {
  let end = header.find("\t").unwrap_or(header.length())
  let name = header[:end]
  if name == "/dev/null" {
    return "/dev/null"
  }
  guard strip_components(name, strip) is Some(label) else { return "/dev/null" }
  label + header[end:].to_owned()
}

///|
pub fn reject_bytes(
  patch : FilePatch,
  results : Array[HunkResult],
  reverse : Bool,
  format? : Format,
  strip? : Int32,
) -> Bytes {
  let unified = format.unwrap_or(patch.format) == Unified
  let normal = patch.format == Normal
  let output = StringBuilder()
  let mut header = false
  for index, result in results {
    guard result is Rejected(output_delta~, ..) else { continue }
    let hunk = patch.hunks[index]
    let old_start = (if reverse { hunk.new_start } else { hunk.old_start }) +
      output_delta
    let new_start = (if reverse { hunk.old_start } else { hunk.new_start }) +
      output_delta
    let old_count = if reverse { hunk.new_count } else { hunk.old_count }
    let new_count = if reverse { hunk.old_count } else { hunk.new_count }
    if !header {
      let old_header = reject_header(
        if reverse {
          patch.new_header
        } else {
          patch.old_header
        },
        strip,
      )
      let new_header = reject_header(
        if reverse {
          patch.old_header
        } else {
          patch.new_header
        },
        strip,
      )
      if patch.index_header is Some(index) &&
        strip_components(index, strip) is Some(name) {
        output.write_string("Index: " + name + "\n")
      }
      output.write_string(
        (if unified { "--- " } else { "*** " }) + old_header + "\n",
      )
      output.write_string(
        (if unified { "+++ " } else { "--- " }) + new_header + "\n",
      )
      header = true
    }
    let old_rows : Array[(String, Line)] = []
    let new_rows : Array[(String, Line)] = []
    let mut cursor = 0
    if unified {
      output.write_string(
        "@@ -" +
        unified_range(old_start, old_count) +
        " +" +
        unified_range(new_start, new_count) +
        " @@" +
        hunk.section +
        "\n",
      )
    }
    while cursor < hunk.changes.length() {
      let change = hunk.changes[cursor]
      if change.kind == ' ' {
        if unified {
          reject_line(output, " ", change.line)
        } else {
          old_rows.push(("  ", change.line))
          new_rows.push(("  ", change.line))
        }
        cursor += 1
        continue
      }
      let group = hunk.change_group(cursor)
      let old = group.filter(change => {
        reversed_kind(change.kind, reverse) == '-'
      })
      let newer = group.filter(change => {
        reversed_kind(change.kind, reverse) == '+'
      })
      for change in old {
        if unified {
          reject_line(output, "-", change.line)
        } else {
          old_rows.push(
            (if normal || newer.is_empty() { "- " } else { "! " }, change.line),
          )
        }
      }
      for change in newer {
        if unified {
          reject_line(output, "+", change.line)
        } else {
          new_rows.push(
            (if normal || old.is_empty() { "+ " } else { "! " }, change.line),
          )
        }
      }
      cursor += group.length()
    }
    if !unified {
      output.write_string(
        "***************" +
        hunk.section +
        "\n*** " +
        context_range_text(old_start, old_count) +
        (if patch.legacy_context { "\n" } else { " ****\n" }),
      )
      for (prefix, line) in old_rows {
        reject_line(output, prefix, line)
      }
      output.write_string(
        "--- " +
        context_range_text(new_start, new_count) +
        (if patch.legacy_context { " -----\n" } else { " ----\n" }),
      )
      for (prefix, line) in new_rows {
        reject_line(output, prefix, line)
      }
    }
  }
  @bytere.bytes(output.to_string())
}
