///|
fn Entry::format_path(self : Entry, field : Char) -> String {
  let path = self.path
  match field {
    'H' => self.root
    'p' => path
    'P' =>
      if self.depth == 0 {
        ""
      } else {
        let offset = self.root.length()
        if offset < path.length() && path_separator(path[offset]) {
          path[offset + 1:].to_owned()
        } else {
          path[offset:].to_owned()
        }
      }
    'f' => {
      let base = base_name(path)
      if path.length() > 0 &&
        path_separator(path[path.length() - 1]) &&
        base != "/" &&
        base != "" {
        base + "/"
      } else {
        base
      }
    }
    'h' => {
      let mut end = path.length()
      while end > 0 && path_separator(path[end - 1]) {
        end -= 1
      }
      let limit = if end > 1 { end } else { path.length() }
      for index = limit - 1; index >= 0; index = index - 1 {
        if path_separator(path[index]) {
          return path[:index].to_owned()
        }
      }
      "."
    }
    _ => abort("unexpected pathname directive")
  }
}

///|
async fn pad_output(out : &@io.Writer, byte : Byte, count : Int32) -> Unit {
  if count <= 0 {
    return
  }
  let chunk = Bytes::make(count.min(4096), byte)
  for remaining = count; remaining > 0; remaining = remaining - chunk.length() {
    if remaining >= chunk.length() {
      out.write(chunk)
    } else {
      out.write(chunk[:remaining].to_owned())
    }
  }
}

///|
async fn Entry::print_format(
  self : Entry,
  parts : Array[@expression.FormatPart],
  out : &@io.Writer,
  buffered : @stream.BlockWriter?,
) -> Bool {
  if self.kind is None &&
    parts.any(p => p is Field('y' | 'Y' | 's', _, _, _, _, _)) {
    return false
  }
  for part in parts {
    match part {
      Literal(bytes) => out.write(bytes)
      Flush => if buffered is Some(buffer) { buffer.flush() }
      Field(field, width, precision, left, zero, sign) => {
        let text = match field {
          'd' => self.depth.to_string()
          'y' | 'Y' => self.format_kind(field == 'Y')
          's' => {
            guard self.byte_size() is Some(n) else { return false }
            n.to_string()
          }
          _ => self.format_path(field)
        }
        let bytes = @utf8.encode(text)
        let length = if field == 'd' {
          if self.depth == 0 && precision == Some(0) {
            0
          } else {
            bytes.length()
          }
        } else {
          bytes.length().min(precision.unwrap_or(bytes.length()))
        }
        let prefix = if field == 'd' { sign } else { "" }
        let leading = if field == 'd' {
          (precision.unwrap_or(0) - length).max(0)
        } else {
          0
        }
        let padding = (width - length - leading).max(0) - prefix.length()
        let zero_pad = zero && !left && field == 'd' && precision is None
        if !left && !zero_pad {
          pad_output(out, b' ', padding)
        }
        if prefix != "" {
          out.write(prefix)
        }
        pad_output(out, b'0', if zero_pad { padding } else { leading })
        if length == bytes.length() {
          out.write(bytes)
        } else if length != 0 {
          out.write(bytes[:length].to_owned())
        }
        if left {
          pad_output(out, b' ', padding)
        }
      }
    }
  }
  true
}

///|
async fn Entry::format_kind(self : Entry, target : Bool) -> String {
  let kind = self.kind.unwrap()
  let code = if target && kind == SymLink {
    kind_code(@fs.kind(self.lookup)) catch {
      @os_error.OSError(_) as err if err.is_ENOENT() || err.is_ENOTDIR() => b'N'
      @os_error.OSError(_) as err if is_link_loop(err) => b'L'
      @os_error.OSError(_) as err => {
        @stdio.stderr.write(
          "find: \{@quoting.locale_word(self.path)}: \{find_os_message(err)}\n",
        )
        b'?'
      }
      err => raise err
    }
  } else {
    kind_code(kind)
  }
  code.to_int().to_char().unwrap().to_string()
}
