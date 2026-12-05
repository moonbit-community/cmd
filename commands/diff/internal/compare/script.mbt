///|
#derive(Eq)
pub(all) enum ScriptFormat {
  Ed
  Rcs
}

///|
priv struct ScriptChange {
  old : Int32
  removed : Int32
  added : ArrayView[Edit]
}

///|
pub fn script_output(
  changes : Array[Edit],
  format : ScriptFormat,
  options~ : CompareOptions = compare_options(),
  offset~ : Int32 = 0,
) -> Bytes {
  let output = PatchOutput::new()
  let reverse : Array[ScriptChange] = []
  let mut i = 0
  let mut old = offset
  while i < changes.length() {
    if changes[i] is Equal(_) {
      old += 1
      i += 1
      continue
    }
    let start = i
    while i < changes.length() && changes[i] is Remove(_) {
      i += 1
    }
    let removed = i - start
    let middle = i
    while i < changes.length() && changes[i] is Add(_) {
      i += 1
    }
    let group = { old, removed, added: changes[middle:i], }
    old += removed
    if (options.ignore_blank_lines || options.ignore_lines is Some(_)) &&
      !changes[start:i].iter().any(e => meaningful(e, options)) {
      continue
    }
    match format {
      Ed => reverse.push(group)
      Rcs => {
        if removed > 0 {
          output.write_string("d\{group.old + 1} \{removed}\n")
        }
        if !group.added.is_empty() {
          output.write_string("a\{old} \{group.added.length()}\n")
          for edit in group.added {
            if edit is Add(line) {
              output.script_line(line, options)
              if line.terminated {
                output.bytes.write_byte(b'\n')
              }
            }
          }
        }
      }
    }
  }
  for group in reverse.rev_iter() {
    output.write_string(range(group.old, group.removed, false))
    if group.added.is_empty() {
      output.write_string("d\n")
      continue
    }
    output.write_string(if group.removed == 0 { "a\n" } else { "c\n" })
    let mut insert = true
    for edit in group.added {
      if edit is Add(line) {
        if !insert {
          output.write_string("a\n")
        }
        if line.output_value(options) == b"."[:] {
          output.write_string("..\n.\ns/.//\n")
          insert = false
        } else {
          output.script_line(line, options)
          output.bytes.write_byte(b'\n')
          insert = true
        }
      }
    }
    if insert {
      output.write_string(".\n")
    }
  }
  output.bytes.to_bytes()
}

///|
fn PatchOutput::script_line(
  self : PatchOutput,
  line : Line,
  options : CompareOptions,
) -> Unit {
  let value = line.output_value(options)
  if options.expand_tabs {
    self.expanded(value, "", options)
  } else {
    self.bytes.write_bytesview(value)
  }
}
