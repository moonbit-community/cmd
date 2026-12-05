///|
priv suberror InvalidTekHex {
  InvalidTekHex
}

///|
// Tektronix data records use absolute addresses. Section definitions can
// follow them, overlap, and include zero-filled address ranges.
struct TekImage {
  pages : Map[UInt64, FixedArray[Byte]]
}

///|
pub async fn TekImage::write_section(
  image : TekImage,
  start : UInt64,
  length : Int64,
  writer : &@io.BinaryWriter,
) -> Unit {
  let zero = Bytes::make(4096, b'\x00')
  let mut address = start
  let mut remaining = length
  while remaining > 0 {
    let index = (address & 4095UL).to_int()
    let n = remaining.min((4096 - index).to_int64()).to_int()
    let bytes = match image.pages.get(address >> 12) {
      Some(page) => page.unsafe_reinterpret_as_bytes()
      None => zero
    }
    writer.write(bytes[index:index + n])
    remaining -= n.to_int64()
    address += n.to_uint64()
  }
}

///|
priv struct TekRecord {
  body : Bytes
  mut at : Int32
}

///|
fn TekRecord::field(record : TekRecord) -> BytesView raise InvalidTekHex {
  guard record.at < record.body.length() else { raise InvalidTekHex }
  let nib = nibble(record.body[record.at])
  guard nib >= 0 else { raise InvalidTekHex }
  let length = if nib == 0 { 16 } else { nib }
  let start = record.at + 1
  guard length <= record.body.length() - start else { raise InvalidTekHex }
  record.at = start + length
  record.body[start:record.at]
}

///|
fn TekRecord::number(record : TekRecord) -> UInt64 raise InvalidTekHex {
  let mut number = 0UL
  for b in record.field() {
    let digit = nibble(b)
    guard digit >= 0 else { raise InvalidTekHex }
    number = (number << 4) | digit.to_uint64()
  }
  number
}

///|
async fn tek_sections(
  file : @fs.File,
  size : Int64,
  path : String,
  report : async (String) -> Unit,
) -> Array[Section] {
  let view = file.at(0L)
  let names : Array[Bytes] = []
  let ranges : Map[Bytes, (UInt64, Int64)?] = Map([])
  let image : TekImage = { pages: Map([]), }
  while view.peek() is Some(chunk) {
    guard chunk.find(b"%") is Some(at) else {
      view.drop_exactly(chunk.length())
      continue
    }
    view.drop_exactly(at + 1)
    let head = view.read_exactly(5)
    let high = nibble(head[0])
    let low = nibble(head[1])
    if high < 0 || low < 0 {
      break
    }
    let length = (high << 4) + low - 5
    guard length >= 0 else { raise InvalidTekHex }
    let rec : TekRecord = { body: view.read_exactly(length), at: 0, }
    match head[2] {
      b'6' => {
        let mut address = rec.number()
        while rec.at + 1 < length && rec.body[rec.at] != 0 {
          let hi = nibble(rec.body[rec.at])
          let lo = nibble(rec.body[rec.at + 1])
          guard hi >= 0 && lo >= 0 else { raise InvalidTekHex }
          let page_number = address >> 12
          let page = match image.pages.get(page_number) {
            Some(page) => page
            None => {
              let page = FixedArray::make(4096, b'\x00')
              image.pages[page_number] = page
              page
            }
          }
          page[(address & 4095UL).to_int()] = ((hi << 4) | lo).to_byte()
          address += 1
          rec.at += 2
        }
      }
      b'3' => {
        let name = rec.field().to_owned()
        if !ranges.contains(name) {
          names.push(name)
          ranges[name] = None
        }
        while rec.at < length && rec.body[rec.at] != 0 {
          let kind = rec.body[rec.at]
          rec.at += 1
          match kind {
            b'1' => {
              let start = rec.number()
              let end = rec.number()
              let size = end.max(start) - start
              guard size <= 0x7fffffffffffffffUL && (size & 0x80000000UL) == 0UL else {
                raise InvalidTekHex
              }
              if !(name is (b"*ABS*" | b"*UND*" | b"*COM*" | b"*IND*")) {
                ranges[name] = Some((start, size.reinterpret_as_int64()))
              }
            }
            b'0' | b'2'..<=b'4' | b'6'..<=b'8' => {
              ignore(rec.field())
              ignore(rec.number())
            }
            _ => raise InvalidTekHex
          }
        }
      }
      _ => ()
    }
  }
  let sections = []
  for name in names {
    if ranges[name] is Some((start, length)) && length > 0 {
      if length > size {
        truncated_section(
          path,
          @utf8.decode_lossy(name, ignore_bom=false),
          length,
          report,
        )
      } else {
        sections.push(TekSection(image, start, length))
      }
    }
  }
  sections
}
