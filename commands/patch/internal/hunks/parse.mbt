///|
pub(all) suberror PatchError {
  PatchError(String)
}

///|
#derive(Eq)
priv struct Line {
  value : String
  terminated : Bool
}

///|
priv struct Change {
  kind : Char
  line : Line
}

///|
pub struct Hunk {
  old_start : Int32
  old_count : Int32
  new_start : Int32
  new_count : Int32
  priv changes : Array[Change]
  section : String
}

///|
#derive(Eq)
pub(all) enum Format {
  Unified
  Context
  Normal
}

///|
pub(all) struct FilePatch {
  old_name : String
  new_name : String
  hunks : Array[Hunk]
  old_header : String
  new_header : String
  format : Format
  index_header : String?
  stripped_cr : Bool
  preamble : Array[Bytes]
  priv legacy_context : Bool
}

///|
fn lines(data : Bytes) -> Array[Line] {
  let text = @bytere.text(data)
  let result : Array[Line] = []
  let mut start = 0
  for i in 0..<text.length() {
    if text[i] == '\n' {
      result.push({ value: text[start:i].to_owned(), terminated: true, })
      start = i + 1
    }
  }
  if start < text.length() {
    result.push({ value: text[start:].to_owned(), terminated: false, })
  }
  result
}

///|
fn range(text : String, sign : Char) -> (Int32, Int32) raise PatchError {
  if text.is_empty() || text[0].to_int() != sign.to_int() {
    raise PatchError("malformed hunk range")
  }
  let parts = text[1:].split(",").to_array()
  if parts.length() < 1 || parts.length() > 2 {
    raise PatchError("malformed hunk range")
  }
  let start = @string.parse_int(parts[0]) catch {
    _ => raise PatchError("malformed hunk range")
  }
  let count = if parts.length() == 2 {
    @string.parse_int(parts[1]) catch {
      _ => raise PatchError("malformed hunk range")
    }
  } else {
    1
  }
  if start < 0 || count < 0 || (start == 0 && count != 0) {
    raise PatchError("invalid hunk range")
  }
  (start, count)
}

///|
pub fn strip_components(path : StringView, count : Int32?) -> String? {
  let parts = path.split("/").filter(s => !s.is_empty()).to_array()
  let drop = count.unwrap_or((parts.length() - 1).max(0))
  if drop >= parts.length() {
    None
  } else {
    Some(parts[drop:].map(s => s.to_owned()).join("/"))
  }
}

///|
fn header_name(header : String) -> String raise {
  let label = header[:header.find("\t").unwrap_or(header.length())]
  if label.is_empty() {
    raise PatchError("empty file name")
  }
  if label.has_prefix("\"") {
    raise PatchError("quoted file names are not supported")
  }
  @utf8.decode(@bytere.bytes(label))
}

///|
fn Line::text(self : Line, strip_cr : Bool) -> String {
  if strip_cr && self.terminated && self.value.has_suffix("\r") {
    self.value[:self.value.length() - 1].to_owned()
  } else {
    self.value
  }
}

///|
fn mark_unterminated(changes : Array[Change]) -> Unit raise PatchError {
  guard changes.last() is Some(last) else {
    raise PatchError("misplaced no-newline marker")
  }
  if !last.line.terminated {
    raise PatchError("duplicate no-newline marker")
  }
  changes[changes.length() - 1] = {
    ..last,
    line: { ..last.line, terminated: false, },
  }
}

///|
fn parse_unified(
  input : Array[Line],
  start : Int32,
  strip_cr : Bool,
) -> (Array[Hunk], Int32) raise PatchError {
  let hunks : Array[Hunk] = []
  let mut i = start
  while i < input.length() && input[i].value.has_prefix("@@ ") {
    let header = input[i].text(true)
    let fields = header.split(" ").to_array()
    if fields.length() < 4 || fields[0] != "@@" || fields[3] != "@@" {
      raise PatchError("malformed hunk header")
    }
    let (old_start, old_count) = range(fields[1].to_owned(), '-')
    let (new_start, new_count) = range(fields[2].to_owned(), '+')
    let mut section_start = 3
    while section_start + 1 < header.length() &&
          !(header[section_start] == '@' && header[section_start + 1] == '@') {
      section_start += 1
    }
    let section = if section_start + 2 < header.length() {
      input[i].text(strip_cr)[section_start + 2:].to_owned()
    } else {
      ""
    }
    let changes : Array[Change] = []
    let mut removed = 0
    let mut added = 0
    i += 1
    while i < input.length() {
      let line = input[i]
      let value = line.text(strip_cr)
      if value == "\\ No newline at end of file" {
        mark_unterminated(changes)
        i += 1
        continue
      }
      if removed == old_count && added == new_count {
        break
      }
      if value.is_empty() || !line.terminated {
        raise PatchError("incomplete hunk")
      }
      let kind = value[0].to_int().unsafe_to_char()
      if kind != ' ' && kind != '-' && kind != '+' {
        raise PatchError("invalid hunk line")
      }
      if kind != '+' {
        removed += 1
      }
      if kind != '-' {
        added += 1
      }
      if removed > old_count || added > new_count {
        raise PatchError("hunk length does not match header")
      }
      changes.push({
        kind,
        line: { value: value[1:].to_owned(), terminated: true, },
      })
      i += 1
    }
    if removed != old_count || added != new_count {
      raise PatchError("incomplete hunk")
    }
    hunks.push({ old_start, old_count, new_start, new_count, changes, section, })
  }
  (hunks, i)
}

///|
fn context_range(
  text : String,
  prefix : String,
  suffix : String,
) -> (Int32, Int32) raise PatchError {
  if !text.has_prefix(prefix) || !text.has_suffix(suffix) {
    raise PatchError("malformed line range")
  }
  let value = text[prefix.length():text.length() - suffix.length()]
    .trim()
    .to_owned()
  line_range(value[:])
}

///|
fn line_range(value : StringView) -> (Int32, Int32) raise PatchError {
  let pieces = value.split(",").collect()
  if pieces.length() < 1 || pieces.length() > 2 {
    raise PatchError("malformed line range")
  }
  let start = @string.parse_int(pieces[0]) catch {
    _ => raise PatchError("malformed line range")
  }
  let end = if pieces.length() == 2 {
    @string.parse_int(pieces[1]) catch {
      _ => raise PatchError("malformed line range")
    }
  } else {
    start
  }
  if start < 0 || end < start || (start == 0 && end != 0) {
    raise PatchError("invalid line range")
  }
  (start, if start == 0 && end == 0 { 0 } else { end - start + 1 })
}

///|
fn context_rows(
  input : Array[Line],
  start : Int32,
  old : Bool,
  strip_cr : Bool,
) -> (Array[Change], Int32) raise PatchError {
  let result : Array[Change] = []
  let mut i = start
  while i < input.length() {
    let line = input[i]
    let value = line.text(strip_cr)
    if value == "\\ No newline at end of file" {
      mark_unterminated(result)
      i += 1
      continue
    }
    if value.length() < 2 || value[1] != ' ' {
      break
    }
    let kind = value[0].to_int().unsafe_to_char()
    if kind != ' ' && kind != '!' && kind != (if old { '-' } else { '+' }) {
      break
    }
    if !line.terminated {
      raise PatchError("incomplete context line")
    }
    result.push({
      kind: if kind == ' ' {
        ' '
      } else if old {
        '-'
      } else {
        '+'
      },
      line: { value: value[2:].to_owned(), terminated: true, },
    })
    i += 1
  }
  (result, i)
}

///|
fn merge_context(
  old : Array[Change],
  newer : Array[Change],
) -> Array[Change] raise PatchError {
  let old = if old.is_empty() { newer.filter(v => v.kind == ' ') } else { old }
  let newer = if newer.is_empty() {
    old.filter(v => v.kind == ' ')
  } else {
    newer
  }
  let result : Array[Change] = []
  let mut i = 0
  let mut j = 0
  while i < old.length() || j < newer.length() {
    while i < old.length() && old[i].kind == '-' {
      result.push(old[i])
      i += 1
    }
    while j < newer.length() && newer[j].kind == '+' {
      result.push(newer[j])
      j += 1
    }
    if i == old.length() && j == newer.length() {
      break
    }
    if i == old.length() || j == newer.length() || old[i].line != newer[j].line {
      raise PatchError("context sections disagree")
    }
    result.push(old[i])
    i += 1
    j += 1
  }
  result
}

///|
fn parse_context(
  input : Array[Line],
  start : Int32,
  strip_cr : Bool,
) -> (Array[Hunk], Int32) raise PatchError {
  let hunks : Array[Hunk] = []
  let mut i = start
  while i < input.length() && input[i].text(true).has_prefix("***************") {
    let section = if input[i].text(true).length() > 15 {
      input[i].text(strip_cr)[15:].to_owned()
    } else {
      ""
    }
    i += 1
    if i >= input.length() {
      raise PatchError("incomplete context hunk")
    }
    let range_header = input[i].text(true)
    let (old_start, old_count) = context_range(
      range_header,
      "*** ",
      if range_header.has_suffix(" ****") {
        " ****"
      } else {
        ""
      },
    )
    let (old, after_old) = context_rows(input, i + 1, true, strip_cr)
    i = after_old
    if i >= input.length() {
      raise PatchError("incomplete context hunk")
    }
    let range_header = input[i].text(true)
    let (new_start, new_count) = context_range(
      range_header,
      "--- ",
      if range_header.has_suffix(" -----") {
        " -----"
      } else {
        " ----"
      },
    )
    let (newer, after_new) = context_rows(input, i + 1, false, strip_cr)
    i = after_new
    let changes = merge_context(old, newer)
    let removed = changes.filter(v => v.kind != '+').length()
    let added = changes.filter(v => v.kind != '-').length()
    if removed != old_count || added != new_count {
      raise PatchError("context hunk length does not match header")
    }
    hunks.push({ old_start, old_count, new_start, new_count, changes, section, })
  }
  (hunks, i)
}

///|
pub fn parse_patch(
  data : Bytes,
  format? : Format,
  binary~ : Bool = false,
  explicit_target~ : Bool = false,
) -> Array[FilePatch] raise {
  let input = lines(data)
  let files : Array[FilePatch] = []
  let mut i = 0
  let mut index_header = None
  let mut preamble_start = 0
  while i < input.length() {
    let text = input[i].text(true)
    if text.has_prefix("GIT binary patch") ||
      text.has_prefix("new file mode ") ||
      text.has_prefix("deleted file mode ") ||
      text.has_prefix("old mode ") ||
      text.has_prefix("new mode ") ||
      text.has_prefix("rename ") ||
      text.has_prefix("copy ") {
      raise PatchError("binary, rename and mode patches are not supported")
    }
    if text.has_prefix("Index:") {
      index_header = Some(text[6:].trim().to_owned())
      i += 1
      continue
    }
    let (kind, headers) = if text.has_prefix("--- ") || text.has_prefix("*** ") {
      let unified = text.has_prefix("--- ")
      let prefix = if unified { "+++ " } else { "--- " }
      i += 1
      if i == input.length() || !input[i].value.has_prefix(prefix) {
        raise PatchError("missing \{prefix}file header")
      }
      let newer = input[i].text(true)
      i += 1
      (
        if unified {
          Unified
        } else {
          Context
        },
        Some((text[4:].to_owned(), newer[4:].to_owned())),
      )
    } else if text.has_prefix("@@ ") {
      (Unified, None)
    } else if text.has_prefix("***************") {
      (Context, None)
    } else if normal_operator(text) is Some(_) {
      (Normal, None)
    } else {
      i += 1
      continue
    }
    if format is Some(required) && required != kind {
      raise PatchError("unexpected patch format")
    }
    let (old_name, new_name, old_header, new_header) = match headers {
      Some((old, newer)) => {
        // When inferring the target GNU discards Index if file headers are available.
        if !explicit_target {
          index_header = None
        }
        (header_name(old), header_name(newer), old, newer)
      }
      None => {
        let name = match index_header {
          Some(idx) => header_name(idx)
          None => ""
        }
        (name, name, "/dev/null", "/dev/null")
      }
    }
    guard i < input.length() else {
      raise PatchError("file patch has no hunks")
    }
    // GNU distinguishes old context diffs by the last byte of the first
    // range header, before it strips carriage returns from the patch.
    let marker = if kind == Context && i + 1 < input.length() {
      input[i + 1]
    } else {
      input[i]
    }
    let legacy_context = kind == Normal ||
      (kind == Context && !marker.value.has_suffix("*"))
    let stripped_cr = !binary &&
      marker.value.has_suffix("\r") &&
      marker.terminated
    let (hunks, next) = match kind {
      Unified => parse_unified(input, i, stripped_cr)
      Context => parse_context(input, i, stripped_cr)
      Normal => parse_normal(input, i, stripped_cr)
    }
    if hunks.is_empty() {
      raise PatchError("file patch has no hunks")
    }
    let preamble = if !explicit_target && old_name.is_empty() {
      input[preamble_start:i].map(line => @bytere.bytes(line.value))
    } else {
      []
    }
    files.push({
      preamble,
      old_name,
      new_name,
      hunks,
      old_header,
      new_header,
      format: kind,
      index_header,
      stripped_cr,
      legacy_context,
    })
    i = next
    preamble_start = next
    index_header = None
  }
  if files.is_empty() {
    raise PatchError("no unified, context or normal patch found")
  }
  files
}
