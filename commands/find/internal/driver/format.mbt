///|
async fn load_find_zone() -> @time_zone.Zone {
  @time_zone.load(fallback_utc=true) catch {
    _ => @time_zone.load(utc=true)
  }
}

///|
async fn FindEvaluation::local_zone(self : FindEvaluation) -> @time_zone.Zone {
  if self.zone is Some(zone) {
    return zone
  }
  let zone = load_find_zone()
  self.zone = Some(zone)
  zone
}

///|
/// GNU inserts ten fractional digits into ctime and the @, +, S, T and X
/// selectors. The last digit is a zero beyond the filesystem's nanoseconds.
async fn FindEvaluation::format_time(
  self : FindEvaluation,
  stamp : @fsops.FileTimestamp,
  format : @expression.TimeFormat,
) -> Bytes {
  let fraction = if format is (Ctime | Epoch | Calendar(_, fraction=true)) {
    let nanos = stamp.nanoseconds.to_string()
    "." + "0".repeat(9 - nanos.length()) + nanos + "0"
  } else {
    ""
  }
  let text = try {
    match format {
      Epoch => stamp.seconds.to_string() + fraction
      LiteralBytes(bytes) => return bytes
      ZoneName => self.local_zone().abbreviation(stamp.seconds)
      Calendar(spec, ..) =>
        @time_zone.format(self.local_zone().at_unix(stamp.seconds), spec) +
        fraction
      Ctime => {
        let value = self.local_zone().at_unix(stamp.seconds)
        @time_zone.format(value, "%a %b %e %T") +
        fraction +
        " " +
        @time_zone.format(value, "%Y")
      }
    }
  } catch {
    // GNU falls back to epoch seconds if localtime or strftime fails.
    _ => stamp.seconds.to_string() + fraction
  }
  @utf8.encode(text)
}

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
    'f' => base_name(path, keep_separator=true)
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
  context : FindEvaluation,
) -> Bool {
  for part in parts {
    match part {
      Literal(bytes) => out.write(bytes)
      Flush => if buffered is Some(buffer) { buffer.flush() }
      Field(field, width~, precision~, left~, zero~, sign~) => {
        let bytes = match field {
          // GNU findutils 4.10.0 prints the unavailable timespec (-1, -1)
          // for %B@ only. Other selectors still honor string field widths.
          BirthTime(epoch~) => if epoch { b"-1.-000000010" } else { b"" }
          LinkTarget => {
            if self.kind == Some(SymLink) {
              self.failed = true
              @stdio.stderr.write(
                "find: \{@quoting.locale_word(self.path)}: stored symbolic-link target unavailable\n",
              )
            }
            b""
          }
          SecurityContext => {
            self.failed = true
            @stdio.stderr.write(
              "find: getfilecon failed: \{@quoting.locale_word(self.path)}: Operation not supported\n",
            )
            b""
          }
          Depth => @utf8.encode(self.depth.to_string())
          Kind(target) => @utf8.encode(self.format_kind(target))
          Inode => {
            guard self.inode() is Some(number) else { return false }
            @utf8.encode(number.to_string())
          }
          Device | Filesystem => {
            guard self.mount() is Some(mount) else { return false }
            @utf8.encode(
              if field is Device {
                mount.device.to_string()
              } else {
                mount.kind
              },
            )
          }
          Size => {
            guard self.byte_size() is Some(n) else { return false }
            @utf8.encode(n.to_string())
          }
          PathPart(code) => @utf8.encode(self.format_path(code))
          Timestamp(kind, format) => {
            guard self.timestamp(kind) is Some(value) else { return false }
            context.format_time(value, format)
          }
        }
        let length = if field is Depth {
          if self.depth == 0 && precision == Some(0) {
            0
          } else {
            bytes.length()
          }
        } else {
          bytes.length().min(precision.unwrap_or(bytes.length()))
        }
        let prefix = if field is Depth { sign } else { "" }
        let leading = if field is Depth {
          (precision.unwrap_or(0) - length).max(0)
        } else {
          0
        }
        let padding = (width - length - leading).max(0) - prefix.length()
        let zero_pad = zero && !left && field is Depth && precision is None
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
