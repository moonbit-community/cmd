///|
fn GrepOptions::write_field(
  self : GrepOptions,
  buffer : @buffer.Buffer,
  field : @render.Field,
  data : BytesView,
) -> Unit {
  match self.colors {
    Some(colors) => colors.write(buffer, field, data)
    None => buffer.write_bytesview(data)
  }
}

///|
fn GrepOptions::write_text(
  self : GrepOptions,
  buffer : @buffer.Buffer,
  field : @render.Field,
  value : String,
) -> Unit {
  if self.colors is Some(colors) {
    buffer.write_bytesview(colors.opening(field))
  }
  buffer.write_string_utf8(value)
  if self.colors is Some(colors) {
    buffer.write_bytesview(colors.closing(field))
  }
}

///|
fn GrepOptions::write_prefix(
  self : GrepOptions,
  buffer : @buffer.Buffer,
  path : String,
  prefix_filename : Bool,
  number : Int64,
  offset : Int64,
  selected : Bool,
  has_data : Bool,
) -> Unit {
  let sep = if selected { b":" } else { b"-" }
  if prefix_filename {
    self.write_text(buffer, Filename, path)
    if self.null_filename {
      buffer.write_byte(0)
    } else {
      self.write_field(buffer, Separator, sep)
    }
  }
  if self.line_number {
    self.write_text(buffer, Number, self.offset_text(number))
    self.write_field(buffer, Separator, sep)
  }
  if self.byte_offset {
    self.write_text(buffer, Offset, self.offset_text(offset))
    self.write_field(buffer, Separator, sep)
  }
  if self.tab_width != 0 &&
    has_data &&
    (prefix_filename || self.line_number || self.byte_offset) {
    buffer.write_byte(b'\t')
  }
}

///|
async fn write_colored_record(
  palette : @render.Palette,
  record : Record,
  matcher : Matcher,
  options : GrepOptions,
  selected : Bool,
  output : &@io.BinaryWriter,
) -> Unit {
  let data = record.data
  let line : @render.Field = if selected != (options.invert && palette.reverse) {
    SelectedLine
  } else {
    ContextLine
  }
  let matches : @render.Field = if selected {
    SelectedMatch
  } else {
    ContextMatch
  }
  let mut printed = 0
  if selected != options.invert && palette.enabled(matches) {
    let emitter = MatchEmitter::new(record, matcher, options)
    while emitter.hit is Some((start, end)) {
      if end > start {
        output.write(palette.opening(line))
        output.write(data[printed:start])
        output.write(palette.opening(matches))
        output.write(data[start:end])
        output.write(palette.closing(matches))
        printed = end
      }
      emitter.advance(start, end)
    }
  }
  if palette.enabled(line) {
    let end = if data.length() > printed && data[data.length() - 1] == b'\r' {
      data.length() - 1
    } else {
      data.length()
    }
    if end > printed {
      output.write(palette.opening(line))
      output.write(data[printed:end])
      output.write(palette.closing(line))
      printed = end
    }
  }
  output.write(data[printed:])
  output.write(if options.zero_terminated { b"\x00" } else { b"\n" })
}
