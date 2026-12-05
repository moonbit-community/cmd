///|
pub(all) enum Section {
  FileRange(Int64, Int64)
  Records(HexFormat, Int64, Int64)
  TekSection(TekImage, UInt64, Int64)
}

///|
fn fits(total : Int64, offset : Int64, length : Int64) -> Bool {
  offset >= 0 && length >= 0 && offset <= total && length <= total - offset
}

///|
async fn truncated_section(
  path : String,
  name : String,
  length : Int64,
  report : async (String) -> Unit,
) -> Unit {
  let hex = length.reinterpret_as_uint64().to_string(radix=16)
  report("error: \{path}(\{name}) is too large (0x\{hex} bytes)")
  report("\{path}: Reading section \{name} failed: file truncated")
}

///|
/// An explicitly selected binary target treats all bytes as one section.
/// Other installed targets permit BFD to try alternative object formats.
pub async fn sections(
  file : @fs.File,
  path : String,
  target : String?,
  report : async (String) -> Unit,
) -> Array[Section] {
  match target {
    None
    | Some(
      "default"
      | "elf64-x86-64"
      | "elf32-i386"
      | "elf32-iamcu"
      | "elf32-x86-64"
      | "pei-i386"
      | "pe-x86-64"
      | "pei-x86-64"
      | "elf64-little"
      | "elf64-big"
      | "elf32-little"
      | "elf32-big"
      | "srec"
      | "symbolsrec"
      | "verilog"
      | "tekhex"
      | "ihex"
      | "plugin",
    ) => ()
    Some("binary") => {
      let length = file.size()
      return if length > 0 { [FileRange(0L, length)] } else { [] }
    }
    Some(triple) => if !intel_target_triple(triple) { return [] }
  }
  let size = file.size()
  guard size >= 4 else { return [] }
  let header = file.at(0L).read_exactly(size.min(64L).to_int())
  if header[:4] == b"\x7fELF" {
    return elf_sections(file, size, header, path, report)
  }
  if header[0] == b'%' && header[1:4].iter().all(byte => nibble(byte) >= 0) {
    return tek_sections(file, size, path, report) catch {
      InvalidTekHex | @io.ReaderError::UnexpectedEof => []
      err => raise err
    }
  }
  if hex_format(header) is Some(format) {
    return record_sections(file, format) catch {
      InvalidRecord(message) => {
        report(path + ":" + message)
        []
      }
      @io.ReaderError::UnexpectedEof => []
      err => raise err
    }
  }
  coff_sections(file, size, header)
}

///|
fn intel_target_triple(name : String) -> Bool {
  guard name.split_once("-") is Some((arch, rest)) &&
    rest.split_once("-") is Some((_, system)) else {
    return false
  }
  if arch == "ia16" {
    return system == "elf"
  }
  let intel64 = arch == "x86_64"
  guard intel64 || arch is ['i', '3'..<='7', '8', '6'] else { return false }
  for
    prefix in [
      "elf", "rtems", "genode", "dicos", "dragonfly", "netbsd", "openbsd", "linux-",
      "rdos", "redox", "gnu", "haiku",
    ] {
    if system.has_prefix(prefix) {
      return true
    }
  }
  if intel64 {
    system is ("fuchsia" | "pe" | "pep" | "cygwin") ||
    system.has_prefix("mingw")
  } else {
    ["nto", "aros", "lynxos", "moss", "beos", "interix"].any(prefix => {
      system.has_prefix(prefix)
    }) ||
    (system.has_prefix("knetbsd") && system.has_suffix("-gnu"))
  }
}
