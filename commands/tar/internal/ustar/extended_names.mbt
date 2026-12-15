///|
fn extension_header(
  name : Bytes,
  kind : Byte,
  mtime : Int64,
) -> FixedArray[Byte] {
  let header = FixedArray::make(BLOCK, b'\x00')
  put(header, 0, name[:name.length().min(100)])
  octal(header, 100, 7, 0o644L)
  octal(header, 108, 7, 0L)
  octal(header, 116, 7, 0L)
  octal(header, 136, 11, mtime)
  header[156] = kind
  header
}

///|
fn pax_field(output : @buffer.Buffer, key : String, value : Bytes) -> Unit {
  // ASCII key plus space, '=', newline and the byte length of the value.
  let body = key.length() + 3 + value.length()
  let mut length = body + 1
  while length != body + length.to_string().length() {
    length = body + length.to_string().length()
  }
  output.write_string_utf8("\{length} \{key}=")
  output.write_bytesview(value)
  output.write_byte(b'\n')
}

///|
pub suberror InvalidLabel {
  InvalidLabel(String)
}

///|
fn append_volume(
  output : @buffer.Buffer,
  options : HeaderOptions,
  label : String,
  seconds : Int64,
) -> Unit raise {
  let name = @utf8.encode(label)
  match options.format {
    Pax => {
      let fields = @buffer.Buffer()
      pax_field(fields, "GNU.volume.label", name)
      let header = extension_header(
        @utf8.encode(options.pax.global_name),
        b'g',
        seconds,
      )
      append_record(output, header, Pax, fields.to_bytes())
    }
    Gnu | OldGnu => {
      guard name.length() < 100 else {
        raise InvalidLabel(
          "\{label}: Volume label is too long (limit is 99 bytes)",
        )
      }
      let header = FixedArray::make(BLOCK, b'\x00')
      put(header, 0, name)
      octal(header, 136, 11, seconds)
      header[156] = b'V'
      append_record(output, header, V7, b"")
    }
    _ =>
      raise InvalidLabel("GNU features wanted on incompatible archive format")
  }
}

///|
fn pax_name(template : String, path : String) -> Bytes {
  let name = path.trim_end(chars="/")
  let (directory, file) = match name.rev_find("/") {
    Some(i) => (name[:i], name[i + 1:])
    None => ("."[:], name)
  }
  let out = @buffer.Buffer()
  let chars = template.iter()
  for c in chars {
    if out.length() >= 100 {
      break
    }
    if c == '%' {
      match chars.next() {
        Some('d') => out.write_string_utf8(directory)
        Some('f') => out.write_string_utf8(file)
        _ => out.write_byte(b'%')
      }
    } else {
      out.write_string_utf8(c.to_string())
    }
  }
  out.to_bytes()
}

///|
fn put_names(
  output : @buffer.Buffer,
  header : FixedArray[Byte],
  path : String,
  link : Bytes,
  options : HeaderOptions,
  mtime : Int64,
) -> Unit raise {
  let name = @utf8.encode(path)
  let width = if options.format is (OldGnu | V7) { 99 } else { 100 }
  match options.format {
    Ustar | V7 => {
      guard name.length() <= width || options.format is Ustar else {
        raise @archivefs.ArchiveError(
          "name requires a tar extension header: " + path,
        )
      }
      guard link.length() <= 100 else {
        raise @archivefs.ArchiveError(
          "link target exceeds ustar field: " +
          @utf8.decode(link, ignore_bom=false),
        )
      }
      put_ustar_name(header, name, path)
    }
    Gnu | OldGnu => {
      fn write_long(kind : Byte, value : Bytes) -> Unit raise {
        if value.length() > width {
          let extra = extension_header(b"././@LongLink", kind, 0L)
          if !options.numeric_owner {
            put(extra, 265, b"root")
            put(extra, 297, b"root")
          }
          append_record(output, extra, Gnu, value + b"\x00")
        }
      }
      write_long(b'K', link)
      write_long(b'L', name)
      put(header, 0, name[:name.length().min(width)])
    }
    Pax => {
      let fields = @buffer.Buffer()
      if link.length() > 100 && !options.pax.deleted("linkpath") {
        pax_field(fields, "linkpath", link)
      }
      if (name.length() > 100 || name.iter().any(b => b >= 128)) &&
        !options.pax.deleted("path") {
        pax_field(fields, "path", name)
      }
      if options.mtime_nanos != 0 &&
        mtime == options.mtime &&
        !options.pax.deleted("mtime") {
        let fraction = options.mtime_nanos
          .to_string()
          .pad_start(9, '0')
          .trim_end(chars="0")
        pax_field(fields, "mtime", @utf8.encode("\{mtime}.\{fraction}"))
      }
      if fields.length() > 0 {
        let extra = extension_header(
          pax_name(options.pax.header_name, path),
          b'x',
          mtime,
        )
        append_record(output, extra, Pax, fields.to_bytes())
      }
      put(header, 0, name[:name.length().min(width)])
    }
  }
  put(header, 157, link[:link.length().min(100)])
}
