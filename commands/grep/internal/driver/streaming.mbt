///|
// Strategy: grep-span-output
priv struct GrepInput {
  mut reader : @stream.ChunkReader
  delimiter : Bytes
  binary_mode : BinaryMode
  mut bytes : Bytes
  mut position : Int32
  mut offset : Int64
  mut number : Int64
  mut binary : Bool
  mut error : Error?
  mut prefiltered : Bool
  mut pending_match : MatchEmitter?
}

///|
fn GrepInput::new(
  reader : &@io.BinaryReader,
  delimiter : Byte,
  binary_mode : BinaryMode,
  chunk_size~ : Int32 = @stream.chunk_size,
) -> GrepInput {
  {
    reader: @stream.ChunkReader::new(reader, size=chunk_size),
    delimiter: Bytes::from_array([delimiter]),
    binary_mode,
    bytes: b"",
    position: 0,
    offset: 0L,
    number: 0L,
    binary: false,
    error: None,
    prefiltered: false,
    pending_match: None,
  }
}

///|
// A record inside one immutable chunk is a view. Only a cross-chunk record
// needs accumulation; consumed prefixes are never rescanned or recopied.
fn GrepInput::next_buffered(self : GrepInput) -> Record? {
  guard self.error is None else { return None }
  let start = self.position
  guard self.bytes[start:].find(self.delimiter) is Some(relative) else {
    return None
  }
  let end = start + relative
  let offset = self.offset
  self.consume_records(end + 1, 1L)
  Some({
    data: self.bytes[start:end],
    terminated: true,
    number: self.number,
    offset,
  })
}

///|
async fn GrepInput::next(self : GrepInput) -> Record? {
  if self.error is Some(error) {
    raise error
  }
  let offset = self.offset
  let mut pending : @buffer.Buffer? = None
  for ;; {
    if self.position == self.bytes.length() {
      let chunk = self.reader.read() catch {
        error => {
          self.error = Some(@stream.transport_cause(error))
          None
        }
      }
      match chunk {
        None => {
          if pending is Some(buffer) {
            self.number += 1L
            return Some({
              data: buffer.to_bytes()[:],
              terminated: false,
              number: self.number,
              offset,
            })
          }
          if self.error is Some(error) {
            raise error
          }
          return None
        }
        Some(bytes) => {
          self.bytes = bytes
          self.prefiltered = false
          self.position = 0
          if self.binary_mode != Text && bytes.find(b"\x00") is Some(_) {
            self.binary = true
            if self.binary_mode == WithoutMatch {
              return None
            }
          }
        }
      }
    }
    let start = self.position
    self.position = match self.bytes[start:].find(self.delimiter[:]) {
      Some(relative) => start + relative
      None => self.bytes.length()
    }
    let part = self.bytes[start:self.position]
    self.offset += part.length().to_int64()
    if self.position < self.bytes.length() {
      self.position += 1
      self.offset += 1L
      self.number += 1L
      let data = match pending {
        Some(buffer) => {
          buffer.write_bytesview(part)
          buffer.write_byte(self.delimiter[0])
          let bytes = buffer.to_bytes()
          bytes[:bytes.length() - 1]
        }
        None => part
      }
      return Some({ data, terminated: true, number: self.number, offset, })
    }
    if !part.is_empty() {
      let buffer = match pending {
        Some(buffer) => buffer
        None => {
          let buffer = @buffer.Buffer()
          pending = Some(buffer)
          buffer
        }
      }
      buffer.write_bytesview(part)
    }
  }
}

///|
fn Matcher::matches_record(
  self : Matcher,
  record : BytesView,
  ignore_case : Bool,
) -> Bool {
  match self {
    Lookahead(_) => self.search(record, ignore_case)(0) is Some(_)
    Unicode(pattern, whole, word) =>
      pattern.find_span(@bytere.Utf8Record::new(record), whole~, word~)
      is Some(_)
    ManyFixed(set) =>
      set.matches(if ignore_case { folded_bytes(record)[:] } else { record })
    Fixed(patterns, whole, word) => {
      let line = if ignore_case { folded_bytes(record)[:] } else { record }
      fixed_span(patterns, line, 0, whole, word) is Some(_)
    }
    Regular(patterns, whole, word) => {
      for pattern in patterns {
        if pattern.matches(record, whole~, word~) {
          return true
        }
      }
      false
    }
  }
}

///|
priv struct MatchEmitter {
  record : Record
  next : (Int32) -> (Int32, Int32)?
  mut hit : (Int32, Int32)?
  selected : Bool
}

///|
fn Matcher::search(
  self : Matcher,
  data : BytesView,
  ignore_case : Bool,
) -> (Int32) -> (Int32, Int32)? {
  match self {
    Lookahead(body, suffix, positive~) => {
      let candidate = body.search(data, ignore_case)
      let assertion = suffix.search(data, ignore_case)
      // Fixed-width candidates have monotone ends. Retain the next assertion
      // hit across candidates so a failing suffix scans the record only once.
      let mut next = assertion(0)
      position => {
        for start = position; start <= data.length(); {
          guard candidate(start) is Some((left, right)) else { return None }
          if next is Some((offset, _)) && offset < right {
            next = assertion(right)
          }
          if (next is Some((offset, _)) && offset == right) == positive {
            return Some((left, right))
          }
          continue left + 1
        }
        None
      }
    }
    Unicode(pattern, whole, word) => {
      let input = @bytere.Utf8Record::new(data)
      start => pattern.find_span(input, start~, whole~, word~)
    }
    ManyFixed(set) => {
      let line = if ignore_case { folded_bytes(data)[:] } else { data }
      position => set.find_span(line, start=position)
    }
    Fixed(patterns, whole, word) => {
      let line = if ignore_case { folded_bytes(data)[:] } else { data }
      position => fixed_span(patterns, line, position, whole, word)
    }
    Regular(patterns, whole, word) => {
      let searches = @bytere.search_bytes(patterns, data, whole~, word~)
      position => {
        let mut best : (Int32, Int32)? = None
        for search in searches {
          if search.find_span(start=position) is Some(hit) {
            match best {
              Some((start, end)) =>
                if hit.0 < start || (hit.0 == start && hit.1 > end) {
                  best = Some(hit)
                }
              None => best = Some(hit)
            }
          }
        }
        best
      }
    }
  }
}

///|
fn MatchEmitter::new(
  record : Record,
  matcher : Matcher,
  options : GrepOptions,
) -> MatchEmitter {
  let next = matcher.search(record.data, options.ignore_case)
  let first = next(0)
  { record, next, hit: first, selected: first is Some(_), }
}

///|
fn MatchEmitter::advance(
  self : MatchEmitter,
  start : Int32,
  end : Int32,
) -> Unit {
  let position = if end > start { end } else { start + 1 }
  self.hit = if position > self.record.data.length() {
    None
  } else {
    (self.next)(position)
  }
}

///|
fn MatchEmitter::consume(
  self : MatchEmitter,
  path : String,
  options : GrepOptions,
  prefix_filename : Bool,
  buffer : @buffer.Buffer,
  selected~ : Bool = true,
) -> Bool {
  let record = self.record
  while self.hit is Some((start, end)) {
    if end > start {
      options.write_prefix(
        buffer,
        path,
        prefix_filename,
        record.number,
        record.offset + start.to_int64(),
        selected,
        true,
      )
      options.write_field(
        buffer,
        if selected {
          SelectedMatch
        } else {
          ContextMatch
        },
        record.data[start:end],
      )
      buffer.write_byte(if options.zero_terminated { b'\x00' } else { b'\n' })
    }
    self.advance(start, end)
    if buffer.length() >= @stream.chunk_size {
      return false
    }
  }
  true
}

///|
/// Resume a pending record after output flushing, then consume buffered records
/// synchronously. Only refill and flush cross an async boundary.
fn GrepInput::emit_buffered(
  self : GrepInput,
  path : String,
  matcher : Matcher,
  options : GrepOptions,
  prefix_filename : Bool,
  buffer : @buffer.Buffer,
) -> UInt64 {
  let mut selected = 0UL
  for ;; {
    let emitter = match self.pending_match {
      Some(emitter) => emitter
      None => {
        guard self.next_buffered() is Some(record) else { break }
        let emitter = MatchEmitter::new(record, matcher, options)
        self.pending_match = Some(emitter)
        emitter
      }
    }
    if !emitter.consume(path, options, prefix_filename, buffer) {
      break
    }
    if emitter.selected {
      selected += 1UL
    }
    self.pending_match = None
  }
  selected
}

///|
// Deferred output remains cancellable if the downstream writer stalls.
#warnings("-cancellable_defer")
async fn process_reader(
  reader : &@io.BinaryReader,
  path : String,
  matcher : Matcher,
  options : GrepOptions,
  prefix_filename : Bool,
  preserve_offset~ : Bool = false,
  context? : (@fs.File, Ref[Int64]),
  previous_group~ : Ref[Bool] = Ref(false),
  stdout~ : &@io.BinaryWriter = @stdio.stdout,
  stderr~ : &@io.BinaryWriter = @stdio.stderr,
) -> Bool {
  let input = GrepInput::new(
    reader,
    if options.zero_terminated {
      b'\x00'
    } else {
      b'\n'
    },
    if options.zero_terminated {
      Text
    } else {
      options.binary_mode
    },
    chunk_size=if preserve_offset { 1 } else { @stream.chunk_size },
  )
  let output = @io.BufferedWriter(stdout, size=65536)
  // Record output owns BufferedWriter; span output owns reset-before-write
  // storage. Only the input-error boundary flushes BufferedWriter after failure.
  let spans = @buffer.Buffer(capacity=@stream.chunk_size)
  defer @stream.flush_binary(stdout, spans)
  let before : @deque.Deque[Record] = @deque.Deque([])
  let mut selected_count = 0UL
  let mut emitted_through = 0L
  let mut after = 0
  let mut binary_reported = false
  let require_text = matcher is (Unicode(_) | Lookahead(Unicode(_), _, ..)) &&
    options.binary_mode != Text
  async fn report_binary() {
    if !binary_reported && options.binary_mode == Report {
      @stream.flush_binary(stdout, spans)
      output.flush()
      let name = if path == "-" { "(standard input)" } else { path }
      stderr.write(@utf8.encode("grep: \{name}: binary file matches\n"))
      binary_reported = true
    }
  }
  async fn print_line(record : Record, selected : Bool) {
    if require_text {
      for i = 0; i < record.data.length(); {
        let (c, n) = @textwidth.Profile::Utf8.next(record.data, i)
        if c is None {
          report_binary()
          return
        }
        continue i + n
      }
    }
    if options.only_matching {
      if selected != options.invert {
        let emitter = MatchEmitter::new(record, matcher, options)
        while !emitter.consume(path, options, prefix_filename, spans, selected~) {
          @stream.flush_binary(output, spans)
        }
        @stream.flush_binary(output, spans)
      }
    } else {
      write_record(
        record, matcher, path, options, prefix_filename, selected, output,
      )
    }
    if options.line_buffered {
      output.flush()
    }
  }
  let execution = options.execution(prefix_filename)
  let emit_records = match execution {
    Summary => false
    MatchSpans | BatchedRecords | Records => true
  }
  let unbounded = options.max_count is None
  for ;; {
    let reached = options.max_count is Some(limit) && selected_count >= limit
    if reached && after == 0 {
      break
    }
    if !options.invert && !options.context_enabled {
      input.skip_nonmatching(matcher, options.ignore_case)
    }
    if unbounded &&
      !require_text &&
      execution is BatchedRecords &&
      (!input.binary || options.binary_mode != Report) {
      selected_count += input.collect_records(matcher, options, spans)
      @stream.flush_binary(output, spans)
    }
    if unbounded &&
      !options.line_buffered &&
      execution is MatchSpans &&
      (!input.binary || options.binary_mode != Report) {
      selected_count += input.emit_buffered(
        path, matcher, options, prefix_filename, spans,
      )
      if spans.length() >= @stream.chunk_size {
        @stream.flush_binary(stdout, spans)
        continue
      }
    }
    if unbounded && options.output is Count {
      selected_count += input.count_buffered(
        matcher,
        options.ignore_case,
        options.invert,
      )
    }
    let record = {
      errdefer output.flush()
      match input.next_buffered() {
        Some(record) => Some(record)
        None => input.next()
      }
    }
    guard record is Some(record) else { break }
    if execution is MatchSpans &&
      (!input.binary || options.binary_mode != Report) {
      let emitter = MatchEmitter::new(record, matcher, options)
      if unbounded && !options.line_buffered {
        input.pending_match = Some(emitter)
      } else {
        while !emitter.consume(path, options, prefix_filename, spans) {
          @stream.flush_binary(stdout, spans)
        }
        if options.line_buffered {
          @stream.flush_binary(stdout, spans)
        }
        if emitter.selected {
          selected_count += 1UL
        }
      }
      continue
    }
    let matched = matcher.matches_record(record.data, options.ignore_case)
    let keep = !reached && (if options.invert { !matched } else { matched })
    if keep {
      selected_count += 1UL
      if options.output is (Quiet | NonmatchingFiles) {
        return true
      }
      if options.output is MatchingFiles {
        let entry = @buffer.Buffer()
        options.write_text(entry, Filename, path)
        entry.write_byte(if options.null_filename { 0 } else { b'\n' })
        output.write(entry.to_bytes())
        output.flush()
        return true
      }
    }
    if !emit_records {
      continue
    }
    if input.binary && options.binary_mode == Report {
      if keep {
        report_binary()
      }
      continue
    }
    if keep {
      let first = match before.front() {
        Some(record) => record.number
        None => record.number
      }
      if options.context_enabled &&
        previous_group.val &&
        (emitted_through == 0L || first > emitted_through + 1L) &&
        options.group_separator is Some(separator) {
        let group = @buffer.Buffer()
        options.write_text(group, Separator, separator)
        group.write_byte(b'\n')
        output.write(group.to_bytes())
      }
      while before.pop_front() is Some(context) {
        if context.number > emitted_through {
          print_line(context, false)
          emitted_through = context.number
        }
      }
      print_line(record, true)
      if options.context_enabled {
        previous_group.val = true
      }
      emitted_through = record.number
      after = options.after_context
      if after > 0 &&
        options.max_count == Some(selected_count) &&
        context is Some((file, position)) {
        // The next process must see the first context record again. The
        // one-byte stdin reader has consumed exactly through this match.
        if @async.platform is MacOS {
          // Darwin exposes no inherited offset. Reject a detectable mismatch
          // before reading context from an unrelated part of the file.
          let view = file.at(position.val + record.offset)
          let expected = (input.offset - record.offset).to_int()
          let data = view.peek_exactly(expected)
          if data[:record.data.length()] != record.data ||
            (
              record.terminated &&
              data[record.data.length()] != input.delimiter[0]
            ) {
            output.flush()
            raise SelectionError(
              2, "cannot locate context on pre-positioned standard input",
            )
          }
        }
        position.val += input.offset
        // Preserve the binary detection boundary too. A NUL beyond the
        // requested context must not suppress a preceding text record.
        input.reader = @stream.ChunkReader::new(file.at(position.val), size=1)
      }
    } else if after > 0 {
      print_line(record, false)
      emitted_through = record.number
      after -= 1
    }
    if options.before_context > 0 {
      before.push_back(record)
      if before.length() > options.before_context {
        ignore(before.pop_front())
      }
    }
  }
  if input.binary && options.binary_mode == WithoutMatch {
    selected_count = 0UL
  }
  if options.output is Count ||
    (options.output is NonmatchingFiles && selected_count == 0UL) {
    let summary = @buffer.Buffer()
    if options.output is NonmatchingFiles || prefix_filename {
      options.write_text(summary, Filename, path)
      if options.null_filename {
        summary.write_byte(0)
      } else if options.output is Count {
        options.write_field(summary, Separator, b":")
      }
    }
    if options.output is Count {
      summary.write_string_utf8(selected_count.to_string())
    }
    if options.output is Count || !options.null_filename {
      summary.write_byte(b'\n')
    }
    output.write(summary.to_bytes())
  }
  output.flush()
  selected_count > 0UL
}
