///|
/// Satisfies `WriteColor` but ignores all color/hyperlink settings.
pub struct NoColor {
  priv wtr : &Write
}

///|
/// Create a new writer that satisfies `WriteColor` but drops all color
/// information.
pub fn NoColor::new(wtr : &Write) -> NoColor {
  { wtr, }
}

///|
pub impl Write for NoColor with fn try_write_slice(self, buf, start, end) {
  self.wtr.try_write_slice(buf, start, end)
}

///|
pub impl Write for NoColor with fn write_slice(self, buf, start, end) {
  self.wtr.write_slice(buf, start, end)
}

///|
pub impl Write for NoColor with fn write_bytes(self, bytes) {
  self.wtr.write_bytes(bytes)
}

///|
pub impl Write for NoColor with fn flush(self) {
  self.wtr.flush()
}

///|
pub impl WriteColor for NoColor with fn supports_color(_self) {
  false
}

///|
pub impl WriteColor for NoColor with fn supports_hyperlinks(_self) {
  false
}

///|
pub impl WriteColor for NoColor with fn set_color(_self, _spec) {
  ()
}

///|
pub impl WriteColor for NoColor with fn set_hyperlink(_self, _link) {
  ()
}

///|
pub impl WriteColor for NoColor with fn reset(_self) {
  ()
}

///|
/// Satisfies `WriteColor` using standard ANSI escape sequences.
pub struct Ansi {
  priv wtr : &Write
}

///|
/// Create a new writer that satisfies `WriteColor` using standard ANSI
/// escape sequences.
pub fn Ansi::new(wtr : &Write) -> Ansi {
  { wtr, }
}

///|
pub impl Write for Ansi with fn try_write_slice(self, buf, start, end) {
  self.wtr.try_write_slice(buf, start, end)
}

///|
pub impl Write for Ansi with fn write_slice(self, buf, start, end) {
  self.wtr.write_slice(buf, start, end)
}

///|
pub impl Write for Ansi with fn write_bytes(self, bytes) {
  self.wtr.write_bytes(bytes)
}

///|
pub impl Write for Ansi with fn flush(self) {
  self.wtr.flush()
}

///|
pub impl WriteColor for Ansi with fn supports_color(_self) {
  true
}

///|
pub impl WriteColor for Ansi with fn supports_hyperlinks(_self) {
  true
}

///|
pub impl WriteColor for Ansi with fn set_color(self, spec) {
  ansi_set_color(self.wtr, spec)
}

///|
pub impl WriteColor for Ansi with fn set_hyperlink(self, link) {
  ansi_set_hyperlink(self.wtr, link)
}

///|
pub impl WriteColor for Ansi with fn reset(self) {
  ansi_write_code(self.wtr, reset_code)
}

///|
let reset_code : FixedArray[Byte] = [b'\x1b', b'[', b'0', b'm']

///|
async fn ansi_set_hyperlink(wtr : &Write, link : HyperlinkSpec) -> Unit {
  wtr.write_bytes(b"\x1b]8;;")
  if link.uri is Some(uri) {
    wtr.write_bytes(uri)
  }
  wtr.write_bytes(b"\x1b\\")
}

///|
async fn ansi_set_color(wtr : &Write, spec : ColorSpec) -> Unit {
  if spec.reset {
    ansi_write_code(wtr, reset_code)
  }
  if spec.bold {
    wtr.write_bytes(b"\x1b[1m")
  }
  if spec.dimmed {
    wtr.write_bytes(b"\x1b[2m")
  }
  if spec.italic {
    wtr.write_bytes(b"\x1b[3m")
  }
  if spec.underline {
    wtr.write_bytes(b"\x1b[4m")
  }
  if spec.strikethrough {
    wtr.write_bytes(b"\x1b[9m")
  }
  if spec.fg_color is Some(c) {
    ansi_write_color(wtr, true, c, spec.intense)
  }
  if spec.bg_color is Some(c) {
    ansi_write_color(wtr, false, c, spec.intense)
  }
}

///|
async fn ansi_write_color(
  wtr : &Write,
  fg : Bool,
  color : Color,
  intense : Bool,
) -> Unit {
  let prefix = if fg { "\u{1B}[38" } else { "\u{1B}[48" }
  fn ascii(s : String) -> FixedArray[Byte] {
    FixedArray::makei(s.length(), i => s[i].to_byte())
  }
  fn basic(index : Int32) -> FixedArray[Byte] {
    if intense {
      ascii("\{prefix};5;\{index + 8}m")
    } else {
      let base = if fg { b'3' } else { b'4' }
      [b'\x1b', b'[', base, (0x30 + index).to_byte(), b'm']
    }
  }
  let code = match color {
    Ansi256(n) => ascii("\{prefix};5;\{n.to_int()}m")
    Rgb(r, g, b) =>
      ascii("\{prefix};2;\{r.to_int()};\{g.to_int()};\{b.to_int()}m")
    Black => basic(0)
    Red => basic(1)
    Green => basic(2)
    Yellow => basic(3)
    Blue => basic(4)
    Magenta => basic(5)
    Cyan => basic(6)
    White => basic(7)
  }
  ansi_write_code(wtr, code)
}

///|
async fn ansi_write_code(wtr : &Write, code : FixedArray[Byte]) -> Unit {
  if !wtr.try_write_slice(code, 0, code.length()) {
    wtr.write_slice(code, 0, code.length())
  }
}

///|
/// An in-memory buffer that supports colors, like termcolor's `Buffer`.
///
/// A buffer either uses ANSI escape sequences for colors (`Buffer::ansi`)
/// or ignores colors entirely (`Buffer::no_color`).
pub struct Buffer {
  priv bytes : ByteVec
  priv ansi : Bool
}

///|
/// Create a buffer that drops all color information.
pub fn Buffer::no_color() -> Buffer {
  { bytes: ByteVec::new(), ansi: false, }
}

///|
/// Create a buffer that uses ANSI escape sequences.
pub fn Buffer::ansi() -> Buffer {
  { bytes: ByteVec::new(), ansi: true, }
}

///|
/// Returns a copy of the buffer contents.
pub fn Buffer::to_bytes(self : Buffer) -> Bytes {
  self.bytes.to_bytes()
}

///|
pub impl Write for Buffer with fn write_slice(self, buf, start, end) {
  self.bytes.extend_slice(buf, start, end)
}

///|
pub impl Write for Buffer with fn write_bytes(self, bytes) {
  self.bytes.extend_bytes(bytes)
}

///|
pub impl WriteColor for Buffer with fn supports_color(self) {
  self.ansi
}

///|
pub impl WriteColor for Buffer with fn supports_hyperlinks(self) {
  self.ansi
}

///|
pub impl WriteColor for Buffer with fn set_color(self, spec) {
  if self.ansi {
    ansi_set_color(self.bytes, spec)
  }
}

///|
pub impl WriteColor for Buffer with fn set_hyperlink(self, link) {
  if self.ansi {
    ansi_set_hyperlink(self.bytes, link)
  }
}

///|
pub impl WriteColor for Buffer with fn reset(self) {
  if self.ansi {
    ansi_write_code(self.bytes, reset_code)
  }
}
