///|
async fn etag_condition(path : String, silent : Bool) -> @netops.HttpHeader? {
  let file = Some(
    @fs.open(@platform.normalize_input_separators(path), mode=ReadOnly),
  ) catch {
    @os_error.OSError(code, ..) as error => {
      if !silent {
        let reason = if error.is_ENOENT() {
          "No such file or directory"
        } else if error.is_EACCES() {
          "Permission denied"
        } else if error.is_ENOTDIR() {
          "Not a directory"
        } else {
          match (@async.platform, code) {
            (Linux, 40) | (MacOS, 62) => "Too many levels of symbolic links"
            (Linux, 36) | (MacOS, 63) | (Windows, 206) => "File name too long"
            _ => error.to_string()
          }
        }
        config_diagnostic(
          "Failed to open " + path + ": " + reason,
          prefix=b"Warning: ",
        )
      }
      None
    }
    error => raise error
  }
  let condition = match file {
    None => b"\"\""
    Some(file) => {
      defer file.close()
      let bytes = file.read_all().binary() catch {
          @os_error.OSError(_) => b""
          error => raise error
        }
      if bytes.is_empty() {
        b"\"\""
      } else {
        let value = without_line_endings(bytes)
        if value.iter().all(byte => byte is (b' ' | b'\t')) {
          return None
        }
        value
      }
    }
  }
  Some(@netops.http_header_bytes("If-None-Match", condition))
}

///|
priv enum EntityTagOutput {
  StandardOutput
  NamedFile(@fs.File)
}

///|
async fn EntityTagOutput::open(
  path : String,
  options : Options,
) -> EntityTagOutput? {
  if path == "-" {
    return Some(StandardOutput)
  }
  if options.create_dirs {
    create_output_parents(path)
  }
  let normalized = @platform.normalize_input_separators(path)
  let file = Some(
    @fs.open(
      normalized,
      mode=WriteOnly,
      create_mode=OpenOrCreate,
      permission=0o666,
    ),
  ) catch {
    @os_error.OSError(_) => None
    error => raise error
  }
  match file {
    Some(file) if file.kind() != Directory => return Some(NamedFile(file))
    Some(directory) => directory.close()
    None => ()
  }
  if !options.global.silent {
    config_diagnostic(
      "Failed creating file for saving etags: \"" +
      path +
      "\". Skip this transfer",
      prefix=b"Warning: ",
    )
  }
  None
}

///|
fn EntityTagOutput::close(self : EntityTagOutput) -> Unit {
  if self is NamedFile(file) {
    file.close()
  }
}

///|
async fn EntityTagOutput::header(self : EntityTagOutput, raw : Bytes) -> Unit {
  guard raw is [b'e' | b'E', b't' | b'T', b'a' | b'A', b'g' | b'G', b':', ..] &&
    raw[raw.length() - 1] == b'\n' else {
    return
  }
  let mut start = 5
  let mut end = raw.length() - 1
  while start < end && raw[start] is (b' ' | b'\t') {
    start += 1
  }
  while end > start && raw[end - 1] is (b' ' | b'\x09'..<=b'\x0d') {
    end -= 1
  }
  guard start < end else { return }
  let line = raw[start:end].to_owned() + b"\n"
  try {
    match self {
      StandardOutput => @stdio.stdout.write(line)
      NamedFile(file) if file.kind() == Regular => {
        if file.size() > line.length().to_int64() {
          // Truncation by pathname could change a replacement after a rename.
          // The released Wasm file API can only overwrite or extend this handle.
          raise @netops.transfer_error(
            OutputFailure,
            "cannot shorten ETag output: open-file truncation is unavailable",
          )
        }
        file.write_at(line, position=0L)
      }
      NamedFile(file) => file.write(line)
    }
  } catch {
    @os_error.OSError(_) =>
      raise @netops.transfer_error(
        OutputFailure,
        "Failed writing received data to disk/application",
      )
    error => raise error
  }
}
