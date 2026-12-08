///|
pub(all) struct TableOptions {
  definitions : ColumnDefinitions?
  noheadings : Bool
  hide : ColumnSelection?
  right : ColumnSelection?
  truncate : ColumnSelection?
  noextreme : ColumnSelection?
  wrap : ColumnSelection?
  maxout : Bool
  order : Array[String]?
  tree : TreeOptions?
}

///|
pub fn TableOptions::new() -> TableOptions {
  {
    definitions: None,
    noheadings: false,
    hide: None,
    right: None,
    truncate: None,
    noextreme: None,
    wrap: None,
    maxout: false,
    order: None,
    tree: None,
  }
}

///|
pub fn column_list(value : String) -> Array[String] {
  value
  .split(",")
  .filter_map(part => if part.is_empty() { None } else { Some(part.to_owned()) })
  .collect()
}

///|
pub(all) enum ColumnSelection {
  All
  List(Array[String])
}

///|
pub fn ColumnSelection::parse(value : String) -> ColumnSelection {
  if value == "0" {
    All
  } else {
    List(column_list(value))
  }
}

///|
pub fn ColumnSelection::includes_unnamed(self : ColumnSelection) -> Bool {
  self is List(words) && words.contains("-")
}

///|
priv enum Overflow {
  Whole
  Truncate
  Wrap
}

///|
priv struct DisplayColumn {
  name : String?
  json : JsonKind
  custom_wrap : Bool
  hint : Double
  strict : Bool
  tree : Bool
  position : Int32
  source : Int32
  mut width : Int32
  minimum : Int32
  right : Bool
  overflow : Overflow
  noextreme : Bool
}

///|
pub struct Table {
  priv columns : Array[DisplayColumn]
  priv headings : Array[Field]?
  priv tree : TreeColumns?
  priv maxout : Bool
  priv profile : @textwidth.Profile
}

///|
priv struct Selection {
  names : Map[String, Int32]
  unnamed : Array[Int32]
  hidden : FixedArray[Bool]
}

///|
fn Selection::from_end(self : Selection, offset : Int32) -> Int32? {
  let mut remaining = offset
  for i = self.hidden.length() - 1; i >= 0; i = i - 1 {
    if !self.hidden[i] {
      remaining -= 1
      if remaining == 0 {
        return Some(i)
      }
    }
  }
  None
}

///|
fn Selection::resolve(
  self : Selection,
  selector : String,
) -> Int32 raise Failure {
  let source = if selector == "-1" {
    self.from_end(1)
  } else if selector.iter().all(c => c.is_ascii_digit()) {
    let n = @string.parse_int64(selector, radix=10) catch { _ => 4294967296L }
    guard n <= 4294967295L else {
      raise Failure::Failure(
        "failed to parse column: '\{selector}': Numerical result out of range",
      )
    }
    if n >= 1 && n <= self.hidden.length().to_int64() {
      Some(n.to_int() - 1)
    } else {
      None
    }
  } else {
    self.names.get(selector)
  }
  guard source is Some(source) else {
    raise Failure::Failure("undefined column name '\{selector}'")
  }
  source
}

///|
fn selector_range(word : String) -> (Int32, Int32)? {
  guard word.contains("-") else { return None }
  let text = word.trim_start(chars=" \t\r\n\u000b\u000c")
  let mut end = if text.has_prefix("-") || text.has_prefix("+") { 1 } else { 0 }
  let start = end
  while end < text.length() && text[end] >= '0' && text[end] <= '9' {
    end += 1
  }
  if end == start {
    if text.has_prefix(":") {
      let upper = @string.parse_int64(text[1:], radix=10) catch {
        _ => return None
      }
      return Some((0, upper.to_int()))
    }
    return None
  }
  let low = @string.parse_int64(text[:end], radix=10) catch { _ => return None }
  if end < text.length() && (text[end] == '-' || text[end] == ':') {
    if text[end] == ':' && end + 1 == text.length() {
      return Some((low.to_int(), 0))
    }
    let high = @string.parse_int64(
      text[end + 1:].trim_start(chars=" \t\r\n\u000b\u000c"),
      radix=10,
    ) catch {
      _ => return None
    }
    Some((low.to_int(), high.to_int()))
  } else {
    Some((low.to_int(), low.to_int()))
  }
}

///|
fn Selection::apply(
  self : Selection,
  selectors : ColumnSelection,
  flags : FixedArray[Bool],
) -> Unit raise Failure {
  guard selectors is List(words) else {
    flags.fill(true)
    return
  }
  for word in words {
    if word == "-" {
      continue
    } else if selector_range(word) is Some((low, high)) {
      // Values outside the table select nothing. Negative positions count visible columns.
      let count = flags.length()
      for n in low.max(-count)..<=high.min(count) {
        if n > 0 {
          flags[n - 1] = true
        } else if n < 0 && self.from_end(-n) is Some(i) {
          flags[i] = true
        }
      }
    } else {
      flags[self.resolve(word)] = true
    }
  }
  if selectors.includes_unnamed() {
    for i in self.unnamed {
      flags[i] = true
    }
  }
}

///|
pub fn Table::new(
  widths : Array[Int32],
  options : TableOptions,
  profile~ : @textwidth.Profile,
  width~ : Int32 = 0,
) -> Table raise Failure {
  let declared = options.definitions.map(defs => defs.columns()).unwrap_or([])
  let count = declared.length().max(widths.length())
  let unnamed = ColumnProperty::named(None)
  let properties = FixedArray::makei(count, i => {
    declared.get(i).unwrap_or(unnamed)
  })
  let hidden = FixedArray::makei(count, i => {
    properties[i].flags.contains(Hidden)
  })
  let selection : Selection = { names: Map([]), unnamed: [], hidden, }
  for i, prop in properties {
    if prop.name is Some(name) {
      if !selection.names.contains(name) {
        selection.names[name] = i
      }
    } else {
      selection.unnamed.push(i)
    }
  }
  for i, prop in declared {
    if prop.name is Some(name) && !name.is_empty() {
      let shell_key = shell_name(name)
      if !selection.names.contains(shell_key) {
        selection.names[shell_key] = i
      }
    }
  }
  if options.hide is Some(list) {
    // New unnamed columns are already hidden when relative positions are resolved.
    if list.includes_unnamed() {
      for i in declared.length()..<count {
        hidden[i] = true
      }
    }
    selection.apply(list, hidden)
  }
  let right = FixedArray::makei(count, i => properties[i].flags.contains(Right))
  if options.right is Some(list) {
    selection.apply(list, right)
  }
  let truncate = FixedArray::makei(count, i => {
    properties[i].flags.contains(Clipped)
  })
  if options.truncate is Some(list) {
    selection.apply(list, truncate)
  }
  let noextreme = FixedArray::makei(count, i => {
    properties[i].flags.contains(NoExtremes)
  })
  if options.noextreme is Some(list) {
    selection.apply(list, noextreme)
  } else if selection.from_end(1) is Some(last) {
    noextreme[last] = true
  }
  let wrap = FixedArray::makei(count, i => properties[i].flags.contains(Wrapped))
  if options.wrap is Some(list) {
    selection.apply(list, wrap)
  }
  let tree = options.tree.map(options => {
    let column = selection.resolve(options.column)
    let parent = selection.resolve(options.parent)
    let id = selection.resolve(options.id)
    (column, parent, id)
  })
  let (labels, sources) = selection.order(options.order.unwrap_or([]))
  let headings : Array[Field]? = if options.definitions is Some(_) &&
    !options.noheadings {
    Some(Array::make(count, { data: b""[:], width: 0, }))
  } else {
    None
  }
  let columns : Array[DisplayColumn] = []
  let last_visible = labels.iter().filter(label => !hidden[label]).last()
  for pos, label in labels {
    if !hidden[label] {
      let source = sources[pos]
      let prop = properties[label]
      let header_width = if headings is Some(fields) && prop.name is Some(name) {
        let data = @utf8.encode(name)[:]
        let width = table_width(data, profile)
        fields[source] = { data, width, }
        width
      } else {
        0
      }
      let data_width = widths.get(source).unwrap_or(0)
      let relative = if options.maxout &&
        width > 0 &&
        prop.hint > 0.0 &&
        prop.hint < 1.0 {
        (prop.hint * width.to_double()).to_int() -
        (if last_visible == Some(label) { 0 } else { 1 })
      } else {
        0
      }
      let minimum = relative.max(header_width).max(1)
      let strict = prop.flags.contains(Strict)
      let natural = sized_width(data_width, minimum, prop.hint, strict)
      let empty = natural <= 1 &&
        minimum == 1 &&
        data_width == 0 &&
        (headings is None || prop.name is None)
      columns.push({
        name: prop.name,
        json: prop.json,
        custom_wrap: prop.custom_wrap,
        hint: prop.hint,
        strict,
        tree: prop.flags.contains(Tree) ||
        (tree is Some((column, _, _)) && column == label),
        position: pos,
        source,
        width: if empty {
          0
        } else {
          natural
        },
        minimum: if empty {
          0
        } else {
          minimum
        },
        right: right[label],
        overflow: if truncate[label] {
          Truncate
        } else if wrap[label] && !prop.custom_wrap {
          Wrap
        } else {
          Whole
        },
        noextreme: noextreme[label],
      })
    }
  }
  let tree = tree.map(keys => {
    let (_, parent, id) = keys
    TreeColumns::{ parent, id, }
  })
  { columns, headings, tree, maxout: options.maxout, profile, }
}

///|
fn Selection::order(
  self : Selection,
  words : Array[String],
) -> (Array[Int32], Array[Int32]) raise Failure {
  if words.is_empty() {
    let input = Array::makei(self.hidden.length(), i => i)
    return (input, input)
  }
  let requested = words.map(word => self.resolve(word))
  let last : Map[Int32, Int32] = Map([])
  let mut stop = requested.length()
  for pos, id in requested {
    if pos > 0 && requested[pos - 1] == id {
      stop = pos
      break
    }
    last[id] = pos
  }
  let sources = []
  for pos in 0..<stop {
    let id = requested[pos]
    if last[id] == pos {
      sources.push(id)
    }
  }
  for i in 0..<self.hidden.length() {
    if !last.contains(i) {
      sources.push(i)
    }
  }
  if stop == requested.length() {
    return (sources, sources)
  }
  // In 2.40, moving a column after itself removes that heading and the
  // headings subsequently moved after it. The existing data cells stay put.
  let detached = Set::from_iter(requested[stop:].iter())
  (sources.filter(id => !detached.contains(id)), sources)
}
