///|
fn include_name(path : String, symbol_name : String?) -> String? {
  let raw = match symbol_name {
    Some(name) => name
    None => if path == "-" { return None } else { path }
  }
  let output = StringBuilder()
  if raw.length() > 0 && raw[0] is ('0'..<='9') {
    output.write_string("__")
  }
  for byte in @utf8.encode(raw) {
    output.write_char(
      if byte is (b'a'..<=b'z' | b'A'..<=b'Z' | b'0'..<=b'9') {
        byte.to_int().unsafe_to_char()
      } else {
        '_'
      },
    )
  }
  Some(output.to_string())
}

///|
async fn Output::text(self : Output, text : String) -> Unit {
  self.write(@utf8.encode(text))
}

///|
fn dump_line(data : BytesView, opts : Options, offset : Int64) -> Bytes {
  @codec.dump_line(
    data,
    {
      style: opts.style,
      cols: opts.cols,
      group: opts.group,
      upper: opts.upper,
      ebcdic: opts.ebcdic,
      display_offset: opts.display_offset,
    },
    offset,
    decimal=opts.decimal,
    color=opts.color,
  )
}

///|
// The first zero row is already visible. At EOF xxd also keeps the
// last row, so three zero rows are squeezed only before a nonzero row.
fn finish_zeros(
  output : @buffer.Buffer,
  opts : Options,
  offset : Int64,
  count : Int32,
  eof~ : Bool,
) -> Unit {
  if count < 2 {
    return
  }
  let show_last = eof || count == 2
  if count > 2 && (!eof || count > 3) {
    output.write_bytesview(b"*\n")
  }
  if show_last {
    let zeros = Bytes::make(opts.cols, b'\x00')
    let last = offset - opts.cols.to_int64()
    if count == 3 {
      output.write_bytesview(
        dump_line(zeros, opts, last - opts.cols.to_int64()),
      )
    }
    output.write_bytesview(dump_line(zeros, opts, last))
  }
}

///|
fn write_digits(
  output : @buffer.Buffer,
  data : BytesView,
  opts : Options,
  consumed : Int64,
  column : Int32,
) -> Int32 {
  let mut column = column
  for index, byte in data {
    if opts.style is Include {
      if column > 0 {
        output.write_bytesview(b", ")
      } else if consumed == 0L && index == 0 {
        output.write_bytesview(b"  ")
      } else {
        output.write_bytesview(b",\n  ")
      }
      output.write_bytesview(if opts.upper { b"0X" } else { b"0x" })
    }
    @codec.write_hex_byte(output, byte, upper=opts.upper)
    if opts.cols > 0 {
      column += 1
      if column == opts.cols {
        if opts.style is Plain {
          output.write_byte(b'\n')
        }
        column = 0
      }
    }
  }
  column
}

///|
async fn dump_stream(
  reader : &@io.BinaryReader,
  output : Output,
  opts : Options,
  start_offset : Int64,
  path : String,
) -> Unit {
  let mut carried = 0
  let mut zeros = 0
  let mut offset = start_offset
  let mut consumed = 0L
  let mut column = 0
  let name = if opts.style is Include {
    include_name(path, opts.name).map(name => {
      if opts.capitalize {
        name.to_upper()
      } else {
        name
      }
    })
  } else {
    None
  }
  if name is Some(name) {
    output.text("unsigned char " + name + "[] = {\n")
  }
  let digits = opts.style is (Plain | Include)
  let extra = if digits { 0 } else { opts.cols - 1 }
  let buffer : FixedArray[Byte] = FixedArray::make(
    @stream.chunk_size + extra,
    0,
  )
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while opts.limit != Some(consumed) {
    let maximum = match opts.limit {
      Some(limit) =>
        (limit - consumed).min(@stream.chunk_size.to_int64()).to_int()
      None => @stream.chunk_size
    }
    let count = reader.read_into(
      buffer.mut_view(start=carried, end=carried + maximum),
    )
    if count == 0 {
      break
    }
    let data = bytes[:carried + count]
    let formatted = @buffer.Buffer()
    if digits {
      column = write_digits(formatted, data, opts, consumed, column)
    } else {
      let mut start = 0
      while data.length() - start >= opts.cols {
        let row = data[start:start + opts.cols]
        if opts.autoskip && row.iter().all(byte => byte == b'\x00') {
          if zeros == 0 {
            formatted.write_bytesview(dump_line(row, opts, offset))
          }
          zeros = (zeros + 1).min(4)
        } else {
          finish_zeros(formatted, opts, offset, zeros, eof=false)
          zeros = 0
          formatted.write_bytesview(dump_line(row, opts, offset))
        }
        offset = checked_add(
          offset,
          opts.cols.to_int64(),
          4,
          "xxd: input offset overflow.",
        )
        start += opts.cols
      }
      carried = data.length() - start
      for i in 0..<carried {
        buffer[i] = data[start + i]
      }
    }
    output.write(formatted.to_bytes())
    consumed = checked_add(
      consumed,
      count.to_int64(),
      4,
      "xxd: input offset overflow.",
    )
  }
  match opts.style {
    Plain => if column != 0 || opts.cols == 0 { output.write(b"\n") }
    Include => {
      if consumed > 0L {
        output.write(b"\n")
      }
      if name is Some(name) {
        output.text(
          "};\nunsigned int " +
          name +
          (if opts.capitalize { "_LEN" } else { "_len" }) +
          " = " +
          consumed.to_string() +
          ";\n",
        )
      }
    }
    _ => {
      let formatted = @buffer.Buffer()
      finish_zeros(formatted, opts, offset, zeros, eof=carried == 0)
      if carried > 0 {
        formatted.write_bytesview(dump_line(bytes[:carried], opts, offset))
      }
      output.write(formatted.to_bytes())
    }
  }
}
