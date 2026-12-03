///|
priv suberror CliError {
  CliError(String)
}

///|
const OPEN_END : Int32 = 0x7FFFFFFF

///|
fn parse_positive(text : String, spec : String) -> Int32 raise CliError {
  let n = @string.parse_int(text) catch {
    _ => raise CliError("cut: invalid list: '\{spec}'")
  }
  if n < 1 {
    raise CliError("cut: list positions are numbered from 1: '\{spec}'")
  }
  n
}

///|
fn parse_list(spec : String) -> Array[(Int32, Int32)] raise CliError {
  let ranges : Array[(Int32, Int32)] = []
  for part in spec.split(",") {
    let item = part.to_owned()
    if item is "" {
      raise CliError("cut: invalid list: '\{spec}'")
    }
    let pieces : Array[String] = item
      .split("-")
      .map(v => v.to_owned())
      .collect()
    match pieces {
      [n] => {
        let v = parse_positive(n, spec)
        ranges.push((v, v))
      }
      ["", ""] => raise CliError("cut: invalid list: '\{spec}'")
      [a, b] => {
        let lo = if a is "" { 1 } else { parse_positive(a, spec) }
        let hi = if b is "" { OPEN_END } else { parse_positive(b, spec) }
        if lo > hi {
          raise CliError("cut: invalid decreasing range: '\{spec}'")
        }
        ranges.push((lo, hi))
      }
      _ => raise CliError("cut: invalid list: '\{spec}'")
    }
  }
  if ranges.is_empty() {
    raise CliError("cut: invalid list: '\{spec}'")
  }
  normalize_ranges(ranges)
}

///|
fn normalize_ranges(ranges : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  ranges.sort_by((a, b) => a.0.compare(b.0))
  let merged : Array[(Int32, Int32)] = []
  for range in ranges {
    if !merged.is_empty() {
      let last = merged.length() - 1
      let (lo, hi) = merged[last]
      if range.0 <= hi {
        merged[last] = (lo, Int32::max(hi, range.1))
        continue
      }
    }
    // Adjacent explicit ranges retain their output-delimiter boundary.
    merged.push(range)
  }
  merged
}

///|
fn complement_ranges(ranges : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  let result : Array[(Int32, Int32)] = []
  let mut start = 1
  for (lo, hi) in ranges {
    if start < lo {
      result.push((start, lo - 1))
    }
    if hi == OPEN_END {
      return result
    }
    start = hi + 1
  }
  result.push((start, OPEN_END))
  result
}

///|
fn output_delimiter_bytes(value : String) -> Bytes {
  if value == "" {
    b"\x00"
  } else {
    @utf8.encode(value)
  }
}

///|
priv enum FieldDelimiter {
  Literal(Bytes)
  Blanks(@textwidth.Profile, Bool)
}

///|
fn FieldDelimiter::next(
  self : FieldDelimiter,
  line : BytesView,
  start : Int32,
) -> (Int32, Int32)? {
  match self {
    Literal(bytes) =>
      line[start:].find(bytes).map(i => (start + i, start + i + bytes.length()))
    Blanks(profile, _) => {
      let mut index = start
      while index < line.length() {
        let (c, n) = profile.next(line, index)
        if @textwidth.is_blank(c) {
          let begin = index
          index += n
          while index < line.length() {
            let (c, n) = profile.next(line, index)
            if !@textwidth.is_blank(c) {
              break
            }
            index += n
          }
          return Some((begin, index))
        }
        index += n
      }
      None
    }
  }
}

///|
fn cut_fields_into(
  line : BytesView,
  ranges : Array[(Int32, Int32)],
  delimiter : FieldDelimiter,
  only_delimited : Bool,
  output_delimiter : Bytes,
  kept : @buffer.Buffer,
) -> Bool {
  let trim = delimiter is Blanks(_, true)
  let mut start = 0
  let mut separator = delimiter.next(line, start)
  if trim && separator is Some((0, end)) {
    start = end
    separator = delimiter.next(line, start)
  }
  if separator is None ||
    (trim && separator is Some((_, end)) && end == line.length()) {
    if only_delimited {
      return false
    }
    let end = separator.map(pair => pair.0).unwrap_or(line.length())
    kept.write_bytesview(line[start:end])
    return true
  }
  let mut field = 1
  let mut range_index = 0
  let mut printed = false
  while range_index < ranges.length() {
    let end = separator.map(pair => pair.0).unwrap_or(line.length())
    let (lo, hi) = ranges[range_index]
    if field >= lo {
      if printed {
        kept.write_bytesview(output_delimiter)
      }
      kept.write_bytesview(line[start:end])
      printed = true
      if field == hi {
        range_index += 1
      }
    }
    guard separator is Some((_, next)) else { break }
    if trim && next == line.length() {
      break
    }
    start = next
    field += 1
    separator = delimiter.next(line, start)
  }
  true
}

///|
#inline
fn cut_characters_into(
  line : BytesView,
  ranges : Array[(Int32, Int32)],
  output_delimiter : Bytes?,
  out : @buffer.Buffer,
) -> Unit {
  let mut first = true
  for (lo, hi) in ranges {
    if lo > line.length() {
      break
    }
    if !first && output_delimiter is Some(separator) {
      out.write_bytesview(separator)
    }
    let end = Int32::min(hi, line.length())
    if end == lo {
      out.write_byte(line[lo - 1])
    } else {
      out.write_bytesview(line[lo - 1:end])
    }
    first = false
  }
}

///|
async fn cut_same_delimiter(
  scanner : @stream.LineScanner,
  ranges : Array[(Int32, Int32)],
  delimiter : Byte,
  only_delimited : Bool,
  output_delimiter : Bytes,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  guard scanner.next() is Some(first) else { return }
  let ending = Bytes::from_array([delimiter])
  if !first.terminated {
    if !only_delimited {
      writer.write(first.data)
      writer.write(ending)
    }
    return
  }
  let mut record = Some(first)
  let mut field = 1
  let mut range_index = 0
  let mut selected_field = false
  while record is Some(line) {
    while range_index < ranges.length() && ranges[range_index].1 < field {
      range_index += 1
    }
    if range_index < ranges.length() && ranges[range_index].0 <= field {
      if selected_field {
        writer.write(output_delimiter)
      }
      writer.write(line.data)
      selected_field = true
    }
    field += 1
    record = scanner.next()
  }
  if selected_field || !only_delimited || field > 2 {
    writer.write(ending)
  }
}

///|
// With -b -n GNU selects a scalar when the chosen bytes form a nonempty
// suffix of its encoding. Invalid UTF-8 consumes one byte.
fn cut_utf8_into(
  line : BytesView,
  ranges : Array[(Int32, Int32)],
  byte_positions : Bool,
  separator : Bytes?,
  output : @buffer.Buffer,
) -> Unit {
  let mut at = 0
  let mut position = 0
  let mut range = 0
  let mut printed = false
  while at < line.length() && range < ranges.length() {
    let (_, width) = @textwidth.Profile::Utf8.next(line, at)
    let mut selected = false
    let mut starts_range = false
    let mut contiguous = true
    for _ in 0..<(if byte_positions { width } else { 1 }) {
      position += 1
      while range < ranges.length() && position > ranges[range].1 {
        range += 1
      }
      if range < ranges.length() && position >= ranges[range].0 {
        if !selected {
          starts_range = position == ranges[range].0
        }
        selected = true
      } else if selected {
        contiguous = false
      }
    }
    if selected && contiguous {
      if printed && starts_range && separator is Some(s) {
        output.write_bytesview(s)
      }
      output.write_bytesview(line[at:at + width])
      printed = true
    }
    at += width
  }
}

///|
async fn cut_no_fields(
  reader : &@io.BinaryReader,
  delimiter : Byte,
  record_delimiter : Byte,
  only_delimited : Bool,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  // GNU 9.11's empty selection preserves its block-dependent undelimited fast path.
  let buffer = FixedArray::make(256 * 1024, b'\x00')
  let ending = Bytes::from_array([record_delimiter])
  let mut start = 0
  let mut limit = 0
  let mut eof = false
  for ;; {
    let remaining = limit - start
    if remaining < 4 && !eof {
      for index in 0..<remaining {
        buffer[index] = buffer[start + index]
      }
      let read = reader.read_into(buffer.mut_view(start=remaining))
      start = 0
      limit = remaining + read
      eof = read == 0
    }
    if start == limit {
      return
    }
    if delimiter == record_delimiter {
      if !only_delimited {
        writer.write(ending)
      }
      return
    }
    if !buffer[start:limit].iter().any(byte => byte == delimiter) {
      let mut stop = if eof { limit } else { start }
      if !eof {
        for index = limit - 1; index >= start; index = index - 1 {
          if buffer[index] == record_delimiter {
            stop = index + 1
            break
          }
        }
      }
      if stop > start {
        if !only_delimited {
          writer.write(Bytes::from_array(buffer[start:stop]))
          if eof && buffer[stop - 1] != record_delimiter {
            writer.write(ending)
          }
        }
        start = stop
        continue
      }
    }
    if !only_delimited {
      for index in start..<limit {
        if buffer[index] == record_delimiter {
          writer.write(ending)
        }
      }
    }
    start = limit
  }
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn process_reader(
  reader : &@io.BinaryReader,
  field_ranges : Array[(Int32, Int32)]?,
  char_ranges : Array[(Int32, Int32)]?,
  delimiter : FieldDelimiter,
  record_delimiter : Byte,
  only_delimited : Bool,
  output_delimiter : Bytes?,
  utf8_positions~ : Bool = false,
  no_partial~ : Bool = false,
  writer~ : &@io.BinaryWriter = @stdio.stdout,
) -> Unit {
  if field_ranges is Some(ranges) &&
    ranges.is_empty() &&
    delimiter is Literal(bytes) &&
    bytes.length() == 1 {
    cut_no_fields(reader, bytes[0], record_delimiter, only_delimited, writer~)
    return
  }
  let field_output_delimiter = output_delimiter.unwrap_or(
    match delimiter {
      Literal(bytes) => bytes
      Blanks(_, _) => b"\t"
    },
  )
  if field_ranges is Some(ranges) &&
    delimiter is Literal(bytes) &&
    bytes.length() == 1 &&
    bytes[0] == record_delimiter {
    cut_same_delimiter(
      @stream.LineScanner::from_binary(reader, delimiter=record_delimiter),
      ranges,
      record_delimiter,
      only_delimited,
      field_output_delimiter,
      writer~,
    )
    return
  }
  let scanner = @stream.RecordReader::from_binary(
    reader,
    delimiter=record_delimiter,
  )
  let output = @buffer.Buffer(capacity=@stream.chunk_size)
  defer @stream.flush_binary(writer, output)
  let consume_record : (BytesView, Bool) -> Bool = match
    (field_ranges, char_ranges) {
    (Some(ranges), _) =>
      (line, _) => {
        if cut_fields_into(
            line, ranges, delimiter, only_delimited, field_output_delimiter, output,
          ) {
          output.write_byte(record_delimiter)
        }
        output.length() < @stream.chunk_size
      }
    (None, Some(ranges)) if utf8_positions =>
      (line, _) => {
        cut_utf8_into(line, ranges, no_partial, output_delimiter, output)
        output.write_byte(record_delimiter)
        output.length() < @stream.chunk_size
      }
    (None, Some([(lo, hi)])) =>
      (line, _) => {
        if lo <= line.length() {
          let start = lo - 1
          let end = hi.min(line.length())
          match end - start {
            1 => output.write_byte(line[start])
            8 => output.write_uint64_le(line.unsafe_read_uint64_le(start))
            _ => output.write_bytesview(line[start:end])
          }
        }
        output.write_byte(record_delimiter)
        output.length() < @stream.chunk_size
      }
    (None, Some(ranges)) =>
      (line, _) => {
        cut_characters_into(line, ranges, output_delimiter, output)
        output.write_byte(record_delimiter)
        output.length() < @stream.chunk_size
      }
    _ => (_, _) => true
  }
  while scanner.next_batch() is Some(batch) {
    while !batch.each_while(consume_record) {
      @stream.flush_binary(writer, output)
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args.length() == 1 && metadata_args[0] == "--version" {
    @stdio.stdout.text.write("cut \{MODULE_VERSION}\n")
    return
  }
  let args = @env.args()[1:]
  let parsed = @cli.parse(args, option_specs()) catch {
    @cli.CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("cut: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let only_delimited = parsed.contains("only-delimited")
  let record_delimiter = if parsed.contains("zero-terminated") {
    b'\x00'
  } else {
    b'\n'
  }
  let profile = @textwidth.current()
  let shorthand = parsed.contains("blank-fields")
  let explicit_blank = parsed.contains("whitespace-delimited") ||
    parsed.contains("blank-runs")
  let fields_spec = if shorthand {
    parsed.last_value("blank-fields")
  } else {
    parsed.last_value("fields")
  }
  let chars_spec = parsed.last_value("characters")
  let bytes_spec = parsed.last_value("bytes")
  let literal = parsed.last_value("delimiter").map(output_delimiter_bytes)
  if literal is Some(bytes) && profile.next(bytes, 0).1 != bytes.length() {
    @stdio.stderr.text.write(
      "cut: the delimiter must be a single character\nTry 'cut --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let mut trimmed = false
  let blank_args = parsed.occurrences.get("whitespace-delimited").unwrap_or([])
  let mut blank_index = 0
  for name in parsed.order {
    if name == "blank-runs" {
      trimmed = false
    } else if name == "whitespace-delimited" {
      match blank_args[blank_index] {
        None => trimmed = false
        Some(value) if value != "" && "trimmed".has_prefix(value) =>
          trimmed = true
        Some(value) => {
          @stdio.stderr.text.write(
            "cut: invalid argument '\{value}' for '--whitespace-delimited'\nTry 'cut --help' for more information.\n",
          )
          @env.exit(1)
          return
        }
      }
      blank_index += 1
    }
  }
  let delimiter : FieldDelimiter = match literal {
    Some(bytes) => Literal(bytes)
    None if explicit_blank || shorthand => Blanks(profile, trimmed)
    None => Literal(b"\t")
  }
  let mode_count = parsed.order
    .filter(n => n is ("fields" | "blank-fields" | "characters" | "bytes"))
    .length()
  if mode_count > 1 {
    @stdio.stderr.text.write(
      "cut: only one list may be specified\nTry 'cut --help' for more information.\n",
    )
    @env.exit(1)
    return
  } else if mode_count == 0 {
    @stdio.stderr.text.write(
      "cut: you must specify a list of fields (-f) or characters (-c)\n",
    )
    @env.exit(1)
    return
  }
  if fields_spec is None &&
    (
      parsed.contains("delimiter") ||
      explicit_blank ||
      parsed.contains("only-delimited")
    ) {
    @stdio.stderr.text.write(
      if parsed.contains("delimiter") || explicit_blank {
        "cut: an input delimiter makes sense\n\tonly when operating on fields\nTry 'cut --help' for more information.\n"
      } else {
        "cut: suppressing non-delimited lines makes sense\n\tonly when operating on fields\nTry 'cut --help' for more information.\n"
      },
    )
    @env.exit(1)
    return
  }
  if literal is Some(_) && explicit_blank {
    @stdio.stderr.text.write(
      "cut: -d and -w are mutually exclusive\nTry 'cut --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let (field_ranges, char_ranges) = try {
    let field_ranges = match fields_spec {
      Some(spec) => Some(parse_list(spec))
      None => None
    }
    let selected_chars = match chars_spec {
      Some(spec) => Some(spec)
      None => bytes_spec
    }
    let char_ranges = match selected_chars {
      Some(spec) => Some(parse_list(spec))
      None => None
    }
    if parsed.contains("complement") {
      (field_ranges.map(complement_ranges), char_ranges.map(complement_ranges))
    } else {
      (field_ranges, char_ranges)
    }
  } catch {
    CliError(msg) => {
      @stdio.stderr.text.write("\{msg}\n")
      @env.exit(1)
      return
    }
  }
  let output_delimiter = match parsed.last_value("output-delimiter") {
    Some(value) => Some(output_delimiter_bytes(value))
    None if shorthand => Some(b" ")
    None => None
  }
  let files = parsed.operands
  let sources = if files.is_empty() { ["-"] } else { files }
  let no_partial = bytes_spec is Some(_) && parsed.contains("no-partial")
  let utf8_positions = (chars_spec is Some(_) || no_partial) && profile is Utf8
  let mut failed = false
  for path in sources {
    try {
      if path == "-" {
        process_reader(
          @stdio.stdin,
          field_ranges,
          char_ranges,
          delimiter,
          record_delimiter,
          only_delimited,
          output_delimiter,
          utf8_positions~,
          no_partial~,
        )
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        process_reader(
          file,
          field_ranges,
          char_ranges,
          delimiter,
          record_delimiter,
          only_delimited,
          output_delimiter,
          utf8_positions~,
          no_partial~,
        )
      }
    } catch {
      err => {
        @stdio.stderr.text.write("cut: \{@stream.transport_cause(err)}\n")
        failed = true
        continue
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
