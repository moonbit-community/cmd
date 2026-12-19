///|
priv suberror JoinError {
  JoinError(String)
  JoinOrderError
}

///|
priv struct JoinRow {
  fields : Array[BytesView]
  key : BytesView
}

///|
fn split_fields(line : BytesView, separator : Byte?) -> Array[BytesView] {
  match separator {
    Some(separator) => {
      let fields : Array[BytesView] = []
      let mut start = 0
      for index = 0; index < line.length(); index = index + 1 {
        if line[index] == separator {
          fields.push(line[start:index])
          start = index + 1
        }
      }
      fields.push(line[start:])
      fields
    }
    None => {
      let fields : Array[BytesView] = []
      let mut index = 0
      while index < line.length() {
        while index < line.length() &&
              (line[index] == b' ' || line[index] == b'\t') {
          index += 1
        }
        let start = index
        while index < line.length() &&
              line[index] != b' ' &&
              line[index] != b'\t' {
          index += 1
        }
        if start < index {
          fields.push(line[start:index])
        }
      }
      fields
    }
  }
}

///|
fn compare_bytes(
  left : BytesView,
  right : BytesView,
  ignore_case : Bool,
) -> Int32 {
  if !ignore_case {
    return left.lexical_compare(right)
  }
  let length = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }
  for index = 0; index < length; index = index + 1 {
    let a = left[index]
    let b = right[index]
    let a = if a >= b'a' && a <= b'z' { a.to_int() - 32 } else { a.to_int() }
    let b = if b >= b'a' && b <= b'z' { b.to_int() - 32 } else { b.to_int() }
    if a != b {
      return a - b
    }
  }
  left.length() - right.length()
}

///|
fn parse_output_field(value : String) -> (Int32, Int32)? {
  if value == "0" {
    return Some((0, 0))
  }
  match value.split_once(".") {
    Some((file, field)) => {
      let file_number = @string.parse_int(file) catch { _ => return None }
      let field_number = @string.parse_int(field) catch { _ => return None }
      if (file_number == 1 || file_number == 2) && field_number > 0 {
        Some((file_number, field_number))
      } else {
        None
      }
    }
    None => None
  }
}

///|
fn parse_file_numbers(
  parsed : @args.ParsedArgs,
  name : String,
) -> Array[Int32] raise {
  let values : Array[Int32] = []
  for value in parsed.values(name) {
    let number = @string.parse_int(value) catch {
      _ => raise Failure("join: invalid file number: '\{value}'")
    }
    if number != 1 && number != 2 {
      raise Failure("join: invalid file number: '\{value}'")
    }
    values.push(number)
  }
  values
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn merge_readers(
  reader1 : &@io.BinaryReader,
  reader2 : &@io.BinaryReader,
  field1 : Int32,
  field2 : Int32,
  separator : Byte?,
  all : Array[Int32],
  only : Array[Int32],
  empty : String,
  output_fields : Array[(Int32, Int32)],
  record_delimiter : Byte,
  order_mode : @compare.OrderCheck,
  ignore_case : Bool,
  header : Bool,
  auto_format : Bool,
  name1 : String,
  name2 : String,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  let output = @stream.BlockWriter::from_binary(writer)
  defer output.flush()
  let scanner1 = Input::new(reader1, record_delimiter, field1, name1)
  let scanner2 = Input::new(reader2, record_delimiter, field2, name2)
  let mut unpaired = false
  let next = async fn(input : Input) {
    input.next(output, separator, order_mode, unpaired, ignore_case)
  }
  let mut row1 = next(scanner1)
  let mut row2 = next(scanner2)
  let auto_counts = if auto_format {
    let width1 = match row1 {
      Some(row) => row.fields.length()
      None => 0
    }
    let width2 = match row2 {
      Some(row) => row.fields.length()
      None => 0
    }
    Some((width1, width2))
  } else {
    None
  }
  let rows : JoinOutput = {
    writer: output,
    buffer: @buffer.Buffer(),
    field1,
    field2,
    separator: separator.unwrap_or(b' '),
    empty: @utf8.encode(empty),
    format: output_fields,
    widths: auto_counts,
    delimiter: record_delimiter,
  }
  if header {
    rows.write(row1, row2)
    scanner1.previous_key = None
    scanner2.previous_key = None
    if row1 is Some(_) {
      row1 = next(scanner1)
    }
    if row2 is Some(_) {
      row2 = next(scanner2)
    }
  }
  let emit_left = all.contains(1) || only.contains(1)
  let emit_right = all.contains(2) || only.contains(2)
  let read_run = async fn(input : Input, first : JoinRow) {
    let run = [first]
    while next(input) is Some(row) {
      if compare_bytes(row.key, first.key, ignore_case) != 0 {
        return (run, Some(row))
      }
      if only.is_empty() {
        run.push(row)
      }
    }
    (run, None)
  }
  while row1 is Some(left) && row2 is Some(right) {
    let order = compare_bytes(left.key, right.key, ignore_case)
    if order < 0 {
      if emit_left {
        rows.write(row1, None)
      }
      row1 = next(scanner1)
      unpaired = true
    } else if order > 0 {
      if emit_right {
        rows.write(None, row2)
      }
      row2 = next(scanner2)
      unpaired = true
    } else {
      let (left_run, after_left) = read_run(scanner1, left)
      let (right_run, after_right) = read_run(scanner2, right)
      row1 = after_left
      row2 = after_right
      if only.is_empty() {
        for a in left_run {
          for b in right_run {
            rows.write(Some(a), Some(b))
          }
        }
      }
    }
  }
  while row1 is Some(_) {
    if emit_left {
      rows.write(row1, None)
    }
    row1 = next(scanner1)
  }
  while row2 is Some(_) {
    if emit_right {
      rows.write(None, row2)
    }
    row2 = next(scanner2)
  }
  if scanner1.warned || scanner2.warned {
    raise JoinError("input is not in sorted order")
  }
}

///|
fn join_fields(parsed : @args.ParsedArgs) -> (Int32, Int32) raise Failure {
  let fields : FixedArray[Int32?] = [None, None]
  for (name, value) in parsed.ordered_options() {
    if !(name is ("field1" | "field2" | "join-field")) {
      continue
    }
    let raw = value.unwrap()
    let field = @string.parse_int(raw, radix=10) catch { _ => 0 }
    guard raw.iter().all(ch => ch is ('0'..<='9')) && field >= 1 else {
      raise Failure("invalid field number: '\{raw}'")
    }
    for i in 0..<2 {
      if (i == 0 && name == "field2") || (i == 1 && name == "field1") {
        continue
      }
      if fields[i] is Some(old) && old != field {
        raise Failure("incompatible join fields \{old - 1}, \{field - 1}")
      }
      fields[i] = Some(field)
    }
  }
  (fields[0].unwrap_or(1), fields[1].unwrap_or(1))
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("join \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("join: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let (field1, field2) = join_fields(parsed) catch {
    Failure(msg) => {
      @stdio.stderr.text.write("join: \{msg}\n")
      @env.exit(1)
      return
    }
  }
  let separator = match parsed.last_value("separator") {
    Some(value) => {
      let encoded = @utf8.encode(value)
      if encoded.length() != 1 {
        @stdio.stderr.text.write(
          "join: the separator must be a single byte in C locale\n",
        )
        @env.exit(1)
        return
      }
      Some(encoded[0])
    }
    None => None
  }
  let all = parse_file_numbers(parsed, "after") catch {
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
      return
    }
  }
  let only = parse_file_numbers(parsed, "only") catch {
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
      return
    }
  }
  let empty = parsed.last_value("empty").unwrap_or(DEFAULT_EMPTY)
  let order_mode = @compare.OrderCheck::from_args(parsed)
  let ignore_case = parsed.contains("ignore-case")
  let header = parsed.contains("header")
  let mut auto_format = false
  let output_fields : Array[(Int32, Int32)] = []
  for value in parsed.values("output") {
    if value == "auto" {
      auto_format = true
      continue
    }
    for item in value.split(",") {
      match parse_output_field(item.to_owned()) {
        Some(field) => output_fields.push(field)
        None => {
          let item = item.to_owned()
          if item.has_prefix("1.") || item.has_prefix("2.") {
            @stdio.stderr.text.write(
              "join: invalid field number: '\{item[2:]}'\n",
            )
          } else if item.has_prefix("0") ||
            item.has_prefix("1") ||
            item.has_prefix("2") {
            @stdio.stderr.text.write(
              "join: invalid field specifier: '\{item}'\n",
            )
          } else {
            @stdio.stderr.text.write(
              "join: invalid file number in field spec: '\{item}'\n",
            )
          }
          @env.exit(1)
          return
        }
      }
    }
  }
  let files = parsed.operands
  let record_delimiter = if parsed.contains("zero-terminated") {
    b'\x00'
  } else {
    b'\n'
  }
  if files.length() != 2 {
    @stdio.stderr.text.write(
      "join: expected exactly two files\n\n" + metadata_help(),
    )
    @env.exit(1)
    return
  }
  if files[0] == "-" && files[1] == "-" {
    @stdio.stderr.text.write("join: both inputs cannot be standard input\n")
    @env.exit(1)
    return
  }
  @compare.with_inputs(files[0], files[1], (file1, file2) => {
    merge_readers(
      file1,
      file2,
      field1,
      field2,
      separator,
      all,
      only,
      empty,
      output_fields,
      record_delimiter,
      order_mode,
      ignore_case,
      header,
      auto_format,
      files[0],
      files[1],
    )
  }) catch {
    JoinOrderError => {
      @env.exit(1)
      return
    }
    JoinError(message) => {
      @stdio.stderr.text.write("join: \{message}\n")
      @env.exit(1)
      return
    }
    err => {
      @stdio.stderr.text.write("join: \{@stream.transport_cause(err)}\n")
      @env.exit(1)
      return
    }
  }
}
