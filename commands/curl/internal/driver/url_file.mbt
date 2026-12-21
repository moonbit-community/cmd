///|
priv suberror BadUrlList {
  BadUrlList
}

///|
async fn read_url_list(
  reader : &@io.BinaryReader,
  add : async (String) -> Unit,
) -> Unit {
  let line = @buffer.Buffer()
  async fn finish_line() -> Unit {
    let bytes = line.to_bytes()
    line.reset()
    let mut first = 0
    while first < bytes.length() && bytes[first] is (b' ' | b'\t') {
      first += 1
    }
    if first < bytes.length() && bytes[first] != b'#' {
      add(@utf8.decode(bytes, ignore_bom=false))
    }
  }
  // curl reads text through fgets into 128 bytes, then appends the visible
  // prefix of each piece. A leading NUL ends input even in a continued line.
  let mut piece_length = 0
  let mut after_nul = false
  async fn consume(byte : Byte) -> Bool {
    if byte == b'\x00' {
      if piece_length == 0 {
        return false
      }
      after_nul = true
    }
    if !after_nul {
      // The 8092-byte dynamic buffer includes its terminating NUL and any LF.
      if line.length() >= 8091 {
        raise BadUrlList
      }
      if byte == b'\n' {
        finish_line()
      } else {
        line.write_byte(byte)
      }
    }
    piece_length += 1
    if piece_length == 127 || byte == b'\n' {
      piece_length = 0
      after_nul = false
    }
    true
  }
  let windows_text = @async.platform is Windows
  let mut carriage = false
  // Curl's URL-list reader delivers any buffered prefix when stdio stops,
  // including a read error after a successful open.
  let chunks = @stream.ChunkReader::new(reader, size=4096)
  while (chunks.read() catch {
          @io.ReaderError::TransportError(@os_error.OsError(_), ..) => None
          error => raise error
        })
        is Some(chunk) {
    for byte in chunk {
      if windows_text {
        if carriage && byte != b'\n' {
          if !consume(b'\r') {
            return
          }
        }
        carriage = byte == b'\r'
        if carriage {
          continue
        }
        if byte == b'\x1a' {
          finish_line()
          return
        }
      }
      if !consume(byte) {
        return
      }
    }
  }
  if carriage {
    ignore(consume(b'\r'))
  }
  finish_line()
}
