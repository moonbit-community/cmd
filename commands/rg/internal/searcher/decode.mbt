///|
/// The decoder family of an encoding.
#derive(Eq)
priv enum EncKind {
  Utf8
  Utf16Le
  Utf16Be
  /// A single-byte encoding, indexing `single_byte_names`.
  SingleByte(Int32)
  Gbk
  Gb18030
  Big5
  EucJp
  Iso2022Jp
  ShiftJis
  EucKr
  XUserDefined
}

///|
/// The canonical WHATWG name of the encoding.
fn EncKind::name(self : EncKind) -> String {
  match self {
    Utf8 => "UTF-8"
    Utf16Le => "UTF-16LE"
    Utf16Be => "UTF-16BE"
    SingleByte(i) => single_byte_names[i]
    Gbk => "GBK"
    Gb18030 => "gb18030"
    Big5 => "Big5"
    EucJp => "EUC-JP"
    Iso2022Jp => "ISO-2022-JP"
    ShiftJis => "Shift_JIS"
    EucKr => "EUC-KR"
    XUserDefined => "x-user-defined"
  }
}

///|
/// A character encoding used to transcode input to UTF-8 before searching.
pub struct Encoding {
  priv kind : EncKind
  priv name : String
}

///|
fn is_ascii_whitespace(c : UInt16) -> Bool {
  c is ('\t' | '\n' | '\u{0C}' | '\r' | ' ')
}

///|
/// Implements the Encoding Standard's "get an encoding" for `label`: leading
/// and trailing ASCII whitespace is removed and the label is matched ASCII
/// case-insensitively.
fn lookup_label(label : String) -> EncKind? {
  let mut start = 0
  let mut end = label.length()
  while start < end && is_ascii_whitespace(label[start]) {
    start += 1
  }
  while end > start && is_ascii_whitespace(label[end - 1]) {
    end -= 1
  }
  let sb = StringBuilder()
  for i in start..<end {
    let c = label[i].to_int()
    if c >= 0x80 {
      // All labels are ASCII.
      return None
    }
    let c = if c >= 'A'.to_int() && c <= 'Z'.to_int() { c + 0x20 } else { c }
    sb.write_char(c.unsafe_to_char())
  }
  encoding_kind_for_label(sb.to_string())
}

///|
/// Looks up an encoding by its WHATWG label, like encoding_rs's
/// `Encoding::for_label_no_replacement`: every label of the Encoding Standard
/// is accepted (ASCII case-insensitively, ignoring surrounding ASCII
/// whitespace) except those of the "replacement" encoding.
pub fn Encoding::new(label : String) -> Encoding raise SearchError {
  guard lookup_label(label) is Some(kind) else {
    raise ConfigError("grep config error: unknown encoding: \{label}")
  }
  { kind, name: kind.name(), }
}

///|
/// Returns the canonical WHATWG name of the encoding, e.g. `Shift_JIS`.
pub fn Encoding::name(self : Encoding) -> String {
  self.name
}

///|
/// Returns the encoding indicated by a byte order mark at the start of
/// `buf[start:end]`, along with the BOM length.
fn sniff_bom(
  buf : FixedArray[Byte],
  start : Int32,
  end : Int32,
) -> (EncKind, Int32)? {
  let n = end - start
  if n >= 3 &&
    buf[start] == b'\xEF' &&
    buf[start + 1] == b'\xBB' &&
    buf[start + 2] == b'\xBF' {
    Some((Utf8, 3))
  } else if n >= 2 && buf[start] == b'\xFF' && buf[start + 1] == b'\xFE' {
    Some((Utf16Le, 2))
  } else if n >= 2 && buf[start] == b'\xFE' && buf[start + 1] == b'\xFF' {
    Some((Utf16Be, 2))
  } else {
    None
  }
}

///|
/// Returns true if the slice begins with a UTF-8 or UTF-16 BOM.
fn slice_has_bom(buf : FixedArray[Byte], start : Int32, end : Int32) -> Bool {
  sniff_bom(buf, start, end) is Some(_)
}

///|
priv enum DecodeMode {
  Initial(EncKind?, sniff~ : Bool)
  Passthrough
  Transcode(LegacyDecoder, FixedArray[Byte], Buffer)
  Finished
}

///|
priv struct DecodeReader {
  inner : &Reader
  mut mode : DecodeMode
  mut prefix : BytesView
  mut pending : BytesView
}

///|
fn DecodeReader::new(
  inner : &Reader,
  encoding : EncKind?,
  bom_sniffing : Bool,
) -> DecodeReader {
  {
    inner,
    mode: Initial(encoding, sniff=bom_sniffing),
    prefix: b""[:],
    pending: b""[:],
  }
}

///|
async fn DecodeReader::start(
  self : DecodeReader,
  requested : EncKind?,
  sniff : Bool,
) -> Unit {
  let peek = FixedArray::make(3, b'\x00')
  let mut len = 0
  while len < peek.length() {
    let n = self.inner.read(peek, len, peek.length() - len)
    if n == 0 {
      break
    }
    len += n
  }
  let mut encoding = requested
  let mut offset = 0
  if sniff && sniff_bom(peek, 0, len) is Some((kind, size)) {
    // encoding_rs_io strips a two-byte BOM even at EOF, but only a full
    // three-byte peek lets UTF-16 override the requested decoder.
    offset = size
    if len == 3 && kind != Utf8 {
      encoding = Some(kind)
    }
  }
  self.prefix = peek.unsafe_reinterpret_as_bytes()[offset:len]
  self.mode = match encoding {
    None => Passthrough
    Some(kind) =>
      Transcode(
        LegacyDecoder::new(kind, bom_removal=true),
        FixedArray::make(8192, b'\x00'),
        Buffer(),
      )
  }
}

///|
// The peeked prefix forms its own chunk, including for legacy decoders.
async fn DecodeReader::read_input(
  self : DecodeReader,
  buf : FixedArray[Byte],
  start : Int32,
  len : Int32,
) -> Int32 {
  if self.prefix.is_empty() {
    return self.inner.read(buf, start, len)
  }
  let n = self.prefix.length().min(len)
  buf.blit_from_bytesview(start, self.prefix[:n])
  self.prefix = self.prefix[n:]
  n
}

///|
fn push_char(out : Buffer, c : Int32) -> Unit {
  if c < 0x80 {
    out.write_byte(c.to_byte())
  } else if c < 0x800 {
    out.write_byte((0xC0 | (c >> 6)).to_byte())
    out.write_byte((0x80 | (c & 0x3F)).to_byte())
  } else if c < 0x10000 {
    out.write_byte((0xE0 | (c >> 12)).to_byte())
    out.write_byte((0x80 | ((c >> 6) & 0x3F)).to_byte())
    out.write_byte((0x80 | (c & 0x3F)).to_byte())
  } else {
    out.write_byte((0xF0 | (c >> 18)).to_byte())
    out.write_byte((0x80 | ((c >> 12) & 0x3F)).to_byte())
    out.write_byte((0x80 | ((c >> 6) & 0x3F)).to_byte())
    out.write_byte((0x80 | (c & 0x3F)).to_byte())
  }
}

///|
impl Reader for DecodeReader with fn read(self, buf, start, len) {
  if len == 0 {
    return 0
  }
  while self.pending.is_empty() {
    match self.mode {
      Passthrough => return self.read_input(buf, start, len)
      Finished => return 0
      Initial(requested, sniff~) => self.start(requested, sniff)
      Transcode(decoder, raw, out) => {
        let mut n = self.read_input(raw, 0, raw.length())
        // Some legacy encodings distinguish an empty first chunk of a
        // read from EOF during an incomplete multibyte sequence.
        if n == 0 {
          decoder.decode_empty()
        }
        while n > 0 {
          decoder.feed(raw, 0, n, out)
          if out.length() > 0 {
            break
          }
          n = self.read_input(raw, 0, raw.length())
        }
        if n == 0 {
          decoder.finish(out)
          self.mode = Finished
        }
        self.pending = out.to_bytes()[:]
        out.reset()
      }
    }
  }
  let n = self.pending.length().min(len)
  buf.blit_from_bytesview(start, self.pending[:n])
  self.pending = self.pending[n:]
  n
}
