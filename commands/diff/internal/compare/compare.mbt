///|
#derive(Eq, Debug, Hash)
pub struct Line {
  value : BytesView
  terminated : Bool
}

///|
pub extend Line with Eq::{equal, not_equal}

///|
pub extend Line with Hash::{hash, hash_combine}

///|
pub extend Line with @debug.Debug::{to_repr}

///|
pub enum Edit {
  Equal(Line)
  Remove(Line)
  Add(Line)
}

///|
pub fn lines(data : Bytes) -> Array[Line] {
  let result : Array[Line] = []
  let mut start = 0
  while data[start:].find(b"\n") is Some(relative) {
    let end = start + relative
    result.push({ value: data[start:end], terminated: true, })
    start = end + 1
  }
  if start < data.length() {
    result.push({ value: data[start:], terminated: false, })
  }
  result
}

///|
pub struct CompareOptions {
  ignore_case : Bool
  ignore_all_space : Bool
  ignore_space_change : Bool
  ignore_trailing_space : Bool
  strip_trailing_cr : Bool
  complete_records : Bool
  ignore_blank_lines : Bool
  ignore_lines : LinePattern?
  ignore_tab_expansion : Bool
  expand_tabs : Bool
  initial_tab : Bool
  suppress_blank_empty : Bool
  tabsize : Int64
  profile : @textwidth.Profile
}

///|
pub fn compare_options(
  ignore_case~ : Bool = false,
  complete_records~ : Bool = false,
  ignore_all_space~ : Bool = false,
  ignore_space_change~ : Bool = false,
  ignore_trailing_space~ : Bool = false,
  strip_trailing_cr~ : Bool = false,
  ignore_blank_lines~ : Bool = false,
  ignore_lines? : LinePattern,
  ignore_tab_expansion~ : Bool = false,
  expand_tabs~ : Bool = false,
  initial_tab~ : Bool = false,
  suppress_blank_empty~ : Bool = false,
  tabsize~ : Int64 = 8L,
) -> CompareOptions {
  {
    ignore_case,
    ignore_all_space,
    ignore_space_change,
    ignore_trailing_space,
    strip_trailing_cr,
    ignore_blank_lines,
    ignore_lines,
    complete_records,
    ignore_tab_expansion,
    expand_tabs,
    initial_tab,
    suppress_blank_empty,
    tabsize,
    profile: if expand_tabs || ignore_tab_expansion {
      @textwidth.current()
    } else {
      CBytes
    },
  }
}

///|
fn whitespace(byte : Byte) -> Bool {
  byte == b' ' ||
  byte == b'\t' ||
  byte == b'\r' ||
  byte == b'\x0b' ||
  byte == b'\x0c'
}

///|
fn comparison_key(line : Line, options : CompareOptions) -> Line {
  let mut end = line.value.length()
  if options.strip_trailing_cr &&
    line.terminated &&
    end > 0 &&
    line.value[end - 1] == b'\r' {
    end -= 1
  }
  let ignore_space = options.ignore_all_space ||
    options.ignore_space_change ||
    options.ignore_trailing_space
  if ignore_space {
    while end > 0 && whitespace(line.value[end - 1]) {
      end -= 1
    }
  }
  let value = line.value[:end]
  if options.ignore_tab_expansion &&
    !options.ignore_all_space &&
    !options.ignore_space_change &&
    value.iter().any(b => b is (b' ' | b'\t')) {
    return {
      value: tab_comparison_key(value, options)[:],
      terminated: line.terminated || ignore_space || options.complete_records,
    }
  }
  let transformed = (
      options.ignore_case ||
      options.ignore_all_space ||
      options.ignore_space_change
    ) &&
    value
    .iter()
    .any(byte => {
      (options.ignore_case && byte >= b'A' && byte <= b'Z') ||
      (
        (options.ignore_all_space || options.ignore_space_change) &&
        whitespace(byte)
      )
    })
  if !transformed {
    return {
      value,
      terminated: line.terminated || ignore_space || options.complete_records,
    }
  }
  let out = FixedArray::make(end, b'\x00')
  let mut length = 0
  let mut pending_space = false
  for byte in value {
    if whitespace(byte) {
      if options.ignore_all_space {
        continue
      }
      if options.ignore_space_change {
        pending_space = true
        continue
      }
    }
    if pending_space {
      out[length] = b' '
      length += 1
      pending_space = false
    }
    out[length] = if options.ignore_case && byte >= b'A' && byte <= b'Z' {
      (byte.to_int() + 32).to_byte()
    } else {
      byte
    }
    length += 1
  }
  {
    value: out.unsafe_reinterpret_as_bytes()[:length],
    terminated: line.terminated || ignore_space || options.complete_records,
  }
}

///|
fn blank_line(line : Line, options : CompareOptions) -> Bool {
  let key = comparison_key(line, options)
  key.value.is_empty()
}

///|
fn identical_input_line(left : Line, right : Line, strip_cr : Bool) -> Bool {
  if left.terminated != right.terminated {
    return false
  }
  if !strip_cr || !left.terminated {
    return left.value == right.value
  }
  let left_end = left.value.length() -
    (if left.value.has_suffix(b"\r") { 1 } else { 0 })
  let right_end = right.value.length() -
    (if right.value.has_suffix(b"\r") { 1 } else { 0 })
  left.value[:left_end] == right.value[:right_end]
}

///|
fn changed(flags : Array[Bool], index : Int32) -> Bool {
  index >= 0 && index < flags.length() && flags[index]
}

///|
/// Equivalent records let a change slide without changing either reconstructed
/// input. Prefer joined groups and the latest corresponding group on both sides.
fn align_changes(
  keys : Array[Int32],
  flags : Array[Bool],
  other : Array[Bool],
  first : Int32,
  last : Int32,
) -> Unit {
  let mut at = first
  let mut counterpart = first
  while at < last {
    if !flags[at] {
      while changed(other, counterpart) {
        counterpart += 1
      }
      counterpart += 1
      at += 1
      continue
    }
    let mut begin = at
    while changed(flags, at) {
      at += 1
    }
    while changed(other, counterpart) {
      counterpart += 1
    }
    let mut anchor = last
    for ;; {
      let size = at - begin
      while begin > first && keys[begin - 1] == keys[at - 1] {
        begin -= 1
        at -= 1
        flags[begin] = true
        flags[at] = false
        while changed(flags, begin - 1) {
          begin -= 1
        }
        counterpart -= 1
        while changed(other, counterpart) {
          counterpart -= 1
        }
      }
      anchor = if changed(other, counterpart - 1) { at } else { last }
      while at < last && keys[begin] == keys[at] {
        flags[begin] = false
        flags[at] = true
        begin += 1
        at += 1
        while changed(flags, at) {
          at += 1
        }
        counterpart += 1
        while changed(other, counterpart) {
          anchor = at
          counterpart += 1
        }
      }
      if at - begin == size {
        break
      }
    }
    while at > anchor {
      begin -= 1
      at -= 1
      flags[begin] = true
      flags[at] = false
      counterpart -= 1
      while changed(other, counterpart) {
        counterpart -= 1
      }
    }
  }
}

///|
/// Bidirectional Myers frontiers meet on a shortest path. The two work arrays
/// are reused for every partition; the explicit partition stack holds no traces.
fn middle(
  a : Array[Int32],
  b : Array[Int32],
  first_a : Int32,
  last_a : Int32,
  first_b : Int32,
  last_b : Int32,
  forward : Array[Int32],
  backward : Array[Int32],
) -> (Int32, Int32) {
  let offset = b.length() + 1
  let low = first_a - last_b
  let high = last_a - first_b
  let mut fl = first_a - first_b
  let mut fh = fl
  let mut bl = last_a - last_b
  let mut bh = bl
  let odd = ((fl - bl) & 1) != 0
  forward[fl + offset] = first_a
  backward[bl + offset] = last_a
  for ;; {
    if fl > low {
      fl -= 1
      forward[fl - 1 + offset] = -1
    } else {
      fl += 1
    }
    if fh < high {
      fh += 1
      forward[fh + 1 + offset] = -1
    } else {
      fh -= 1
    }
    for diagonal = fh; diagonal >= fl; diagonal = diagonal - 2 {
      let before = forward[diagonal - 1 + offset]
      let after = forward[diagonal + 1 + offset]
      let mut x = if before < after { after } else { before + 1 }
      let mut y = x - diagonal
      while x < last_a && y < last_b && a[x] == b[y] {
        x += 1
        y += 1
      }
      forward[diagonal + offset] = x
      if odd &&
        diagonal >= bl &&
        diagonal <= bh &&
        backward[diagonal + offset] <= x {
        return (x, y)
      }
    }
    if bl > low {
      bl -= 1
      backward[bl - 1 + offset] = 2147483647
    } else {
      bl += 1
    }
    if bh < high {
      bh += 1
      backward[bh + 1 + offset] = 2147483647
    } else {
      bh -= 1
    }
    for diagonal = bh; diagonal >= bl; diagonal = diagonal - 2 {
      let before = backward[diagonal - 1 + offset]
      let after = backward[diagonal + 1 + offset]
      let mut x = if before < after { before } else { after - 1 }
      let mut y = x - diagonal
      while x > first_a && y > first_b && a[x - 1] == b[y - 1] {
        x -= 1
        y -= 1
      }
      backward[diagonal + offset] = x
      if !odd &&
        diagonal >= fl &&
        diagonal <= fh &&
        x <= forward[diagonal + offset] {
        return (x, y)
      }
    }
  }
}

///|
pub(all) struct EditScript {
  changes : Array[Edit]
  prefix : Int32
}

///|
pub fn edit_script(
  a : Array[Line],
  b : Array[Line],
  options~ : CompareOptions = compare_options(),
  context~ : Int32 = 0,
  minimal~ : Bool = false,
) -> EditScript {
  let mut common_prefix = 0
  while common_prefix < a.length() &&
        common_prefix < b.length() &&
        identical_input_line(
          a[common_prefix],
          b[common_prefix],
          options.strip_trailing_cr,
        ) {
    common_prefix += 1
  }
  let mut common_suffix = 0
  while common_suffix < a.length() - common_prefix &&
        common_suffix < b.length() - common_prefix &&
        identical_input_line(
          a[a.length() - common_suffix - 1],
          b[b.length() - common_suffix - 1],
          options.strip_trailing_cr,
        ) {
    common_suffix += 1
  }
  let prefix = (common_prefix - context).max(0)
  let suffix = (common_suffix - context).max(0)
  // Keep the requested context in the comparison domain. Identical outer
  // records contribute line numbers without allocating keys, flags or edits.
  let a = a[prefix:a.length() - suffix].to_owned()
  let b = b[prefix:b.length() - suffix].to_owned()
  let first = 0
  let ends = [a.length(), b.length()]
  let classes : Map[Line, Int32] = Map([])
  let keys : Array[Array[Int32]] = []
  for side, input in [a, b] {
    let values = Array::make(input.length(), -1)
    for i in first..<ends[side] {
      let key = comparison_key(input[i], options)
      let id = match classes.get(key) {
        Some(id) => id
        None => {
          let id = classes.length()
          classes[key] = id
          id
        }
      }
      values[i] = id
    }
    keys.push(values)
  }
  let flags = [Array::make(a.length(), false), Array::make(b.length(), false)]
  let (indexes, retained) = if minimal {
    (keys.map(side => Array::makei(side.length(), i => i)), keys)
  } else {
    let counts = [
      Array::make(classes.length(), 0),
      Array::make(classes.length(), 0),
    ]
    for side in 0..<2 {
      for i in first..<ends[side] {
        counts[side][keys[side][i]] += 1
      }
    }
    let indexes : Array[Array[Int32]] = []
    let retained : Array[Array[Int32]] = []
    for side in 0..<2 {
      let index : Array[Int32] = []
      let values : Array[Int32] = []
      let discarded = discarded_lines(
        keys[side],
        first,
        ends[side],
        counts[1 - side],
      )
      for i in first..<ends[side] {
        let key = keys[side][i]
        if discarded[i] {
          flags[side][i] = true
        } else {
          index.push(i)
          values.push(key)
        }
      }
      indexes.push(index)
      retained.push(values)
    }
    (indexes, retained)
  }
  let left = retained[0]
  let right = retained[1]
  let forward = Array::make(left.length() + right.length() + 3, 0)
  let backward = Array::make(forward.length(), 0)
  let pending = [(0, left.length(), 0, right.length())]
  while pending.pop() is Some((start_a, end_a, start_b, end_b)) {
    let mut start_a = start_a
    let mut start_b = start_b
    let mut end_a = end_a
    let mut end_b = end_b
    while start_a < end_a && start_b < end_b && left[start_a] == right[start_b] {
      start_a += 1
      start_b += 1
    }
    while start_a < end_a &&
          start_b < end_b &&
          left[end_a - 1] == right[end_b - 1] {
      end_a -= 1
      end_b -= 1
    }
    if start_a == end_a {
      for i in start_b..<end_b {
        flags[1][indexes[1][i]] = true
      }
    } else if start_b == end_b {
      for i in start_a..<end_a {
        flags[0][indexes[0][i]] = true
      }
    } else {
      let (x, y) = middle(
        left, right, start_a, end_a, start_b, end_b, forward, backward,
      )
      pending.push((x, end_a, y, end_b))
      pending.push((start_a, x, start_b, y))
    }
  }
  // Identical edges outside the requested context do not participate in either
  // matching or alignment. Their counts remain in the compact script.
  align_changes(keys[0], flags[0], flags[1], first, ends[0])
  align_changes(keys[1], flags[1], flags[0], first, ends[1])
  let result : Array[Edit] = []
  let mut x = 0
  let mut y = 0
  while x < a.length() || y < b.length() {
    while changed(flags[0], x) {
      result.push(Remove(a[x]))
      x += 1
    }
    while changed(flags[1], y) {
      result.push(Add(b[y]))
      y += 1
    }
    if x < a.length() && y < b.length() {
      result.push(Equal(a[x]))
      x += 1
      y += 1
    }
  }
  { changes: result, prefix, }
}

///|
fn record(
  out : PatchOutput,
  prefix : String,
  line : Line,
  options~ : CompareOptions = compare_options(),
) -> Unit {
  let value = line.output_value(options)
  let mark = if options.initial_tab ||
    (options.suppress_blank_empty && value.is_empty()) {
    let suppress = options.suppress_blank_empty && value.is_empty()
    if prefix == " " || prefix == "  " {
      if suppress {
        ""
      } else if prefix == " " {
        "\t"
      } else {
        " \t"
      }
    } else {
      let flag = prefix[:1].to_owned()
      if suppress {
        flag
      } else {
        flag + "\t"
      }
    }
  } else {
    prefix
  }
  out.write_string(mark)
  if options.expand_tabs {
    out.expanded(value, if prefix.length() == 2 { mark } else { "" }, options)
  } else {
    out.bytes.write_bytesview(value)
  }
  out.bytes.write_byte(b'\n')
  if !line.terminated {
    out.write_string("\\ No newline at end of file\n")
  }
}

///|
fn range(start : Int32, count : Int32, unified : Bool) -> String {
  if count == 1 {
    (start + 1).to_string()
  } else if unified {
    "\{if count == 0 { start } else { start + 1 }},\{count}"
  } else if count == 0 {
    start.to_string()
  } else {
    "\{start + 1},\{start + count}"
  }
}

///|
pub fn meaningful(edit : Edit, options : CompareOptions) -> Bool {
  match edit {
    Equal(_) => false
    Remove(line) | Add(line) =>
      !(options.ignore_blank_lines && blank_line(line, options)) &&
      !(options.ignore_lines is Some(pattern) &&
      pattern.matches(line.output_value(options)))
  }
}

///|
pub fn normal(
  changes : Array[Edit],
  options~ : CompareOptions = compare_options(),
  offset~ : Int32 = 0,
) -> Bytes {
  let output = PatchOutput::new()
  let mut i = 0
  let mut old_line = offset
  let mut new_line = offset
  while i < changes.length() {
    if changes[i] is Equal(_) {
      old_line += 1
      new_line += 1
      i += 1
      continue
    }
    let removed : Array[Line] = []
    let added : Array[Line] = []
    let start = i
    while i < changes.length() {
      match changes[i] {
        Equal(_) => break
        Remove(line) => removed.push(line)
        Add(line) => added.push(line)
      }
      i += 1
    }
    if (options.ignore_blank_lines || options.ignore_lines is Some(_)) &&
      !changes[start:i].iter().any(edit => meaningful(edit, options)) {
      old_line += removed.length()
      new_line += added.length()
      continue
    }
    let operation = if removed.is_empty() {
      "a"
    } else if added.is_empty() {
      "d"
    } else {
      "c"
    }
    output.write_string(
      range(old_line, removed.length(), false) +
      operation +
      range(new_line, added.length(), false) +
      "\n",
    )
    for line in removed {
      record(output, "< ", line, options~)
    }
    if !removed.is_empty() && !added.is_empty() {
      output.write_string("---\n")
    }
    for line in added {
      record(output, "> ", line, options~)
    }
    old_line += removed.length()
    new_line += added.length()
  }
  output.bytes.to_bytes()
}

///|
pub fn unified(
  changes : Array[Edit],
  context : Int32,
  label_a : String,
  label_b : String,
  context_format~ : Bool = false,
  function_lines? : (Array[Line], LinePattern),
  options~ : CompareOptions = compare_options(),
  offset~ : Int32 = 0,
) -> Bytes {
  let output = PatchOutput::new()
  output.write_string(
    if context_format {
      "*** " + label_a + "\n--- " + label_b + "\n"
    } else {
      "--- " + label_a + "\n+++ " + label_b + "\n"
    },
  )
  let old_positions = [offset]
  let new_positions = [offset]
  for edit in changes {
    old_positions.push(
      old_positions.last().unwrap() + (if edit is Add(_) { 0 } else { 1 }),
    )
    new_positions.push(
      new_positions.last().unwrap() + (if edit is Remove(_) { 0 } else { 1 }),
    )
  }
  let groups : Array[(Int32, Int32, Bool)] = []
  let mut i = 0
  while i < changes.length() {
    if changes[i] is Equal(_) {
      i += 1
      continue
    }
    let first = i
    let mut visible = false
    while i < changes.length() && !(changes[i] is Equal(_)) {
      visible = visible || meaningful(changes[i], options)
      i += 1
    }
    groups.push((first, i, visible))
  }
  let mut group = 0
  let mut searched = 0
  let mut heading : BytesView? = None
  while group < groups.length() {
    let (first, last, significant) = groups[group]
    let mut last = last
    let mut visible = significant
    group += 1
    while group < groups.length() {
      let (next, after, significant) = groups[group]
      // An ignored change joins the preceding hunk only if its first line
      // falls inside that hunk's trailing context.
      if next - last >= (if significant { 2 * context + 1 } else { context }) {
        break
      }
      last = after
      visible = visible || significant
      group += 1
    }
    if !visible {
      continue
    }
    let start = (first - context).max(0)
    let end = last + context.min(changes.length() - last)
    let old_start = old_positions[start]
    let new_start = new_positions[start]
    if context_format {
      output.write_string("***************")
    } else {
      output.write_string(
        "@@ -" +
        range(old_start, old_positions[end] - old_start, true) +
        " +" +
        range(new_start, new_positions[end] - new_start, true) +
        " @@",
      )
    }
    if function_lines is Some((original, pattern)) {
      for i = old_start - 1; i >= searched; i = i - 1 {
        let value = original[i].output_value(options)
        if pattern.matches(value) {
          heading = Some(value)
          break
        }
      }
      searched = old_start
      if heading is Some(line) {
        output.function_heading(line)
      }
    }
    output.bytes.write_byte(b'\n')
    if context_format {
      output.write_string(
        "*** " +
        range(old_start, old_positions[end] - old_start, false) +
        " ****\n",
      )
      context_side(output, changes[start:end], true, options)
      output.write_string(
        "--- " +
        range(new_start, new_positions[end] - new_start, false) +
        " ----\n",
      )
      context_side(output, changes[start:end], false, options)
    } else {
      for j in start..<end {
        match changes[j] {
          Equal(line) => record(output, " ", line, options~)
          Remove(line) => record(output, "-", line, options~)
          Add(line) => record(output, "+", line, options~)
        }
      }
    }
  }
  output.bytes.to_bytes()
}

///|
fn context_side(
  output : PatchOutput,
  changes : ArrayView[Edit],
  old : Bool,
  options : CompareOptions,
) -> Unit {
  if !changes
    .iter()
    .any(edit => if old { edit is Remove(_) } else { edit is Add(_) }) {
    return
  }
  let mut i = 0
  while i < changes.length() {
    match changes[i] {
      Equal(line) => {
        record(output, "  ", line, options~)
        i += 1
      }
      _ => {
        let start = i
        let mut remove = false
        let mut add = false
        while i < changes.length() && !(changes[i] is Equal(_)) {
          if changes[i] is Remove(_) {
            remove = true
          } else {
            add = true
          }
          i += 1
        }
        let prefix = if remove && add {
          "! "
        } else if old {
          "- "
        } else {
          "+ "
        }
        for j in start..<i {
          match changes[j] {
            Remove(line) => if old { record(output, prefix, line, options~) }
            Add(line) => if !old { record(output, prefix, line, options~) }
            _ => ()
          }
        }
      }
    }
  }
}
