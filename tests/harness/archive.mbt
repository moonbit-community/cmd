///|
#derive(FromJson, ToJson, Debug, Eq)
pub(all) struct ArchiveMember {
  path : String
  content_hex : String
}

///|
#derive(FromJson, ToJson, Debug, Eq)
pub(all) struct TarRecord {
  path : String
  typeflag : String
  size : Int32
  link : String
  content_hex : String
}

///|
fn tar_field(field : BytesView) -> String raise {
  let end = field.find(b"\x00").unwrap_or(field.length())
  @utf8.decode(field[:end], ignore_bom=false)
}

///|
/// Observe an uncompressed archive through the last block actually written.
/// A fatal create can leave a header whose declared data was never flushed.
fn tar_records(
  bytes : Bytes,
  complete~ : Bool = false,
) -> Array[TarRecord] raise {
  guard bytes.length() % 512 == 0 else { fail("incomplete tar block") }
  let rows = []
  for offset = 0; offset < bytes.length(); {
    let header = bytes[offset:offset + 512]
    if header.iter().all(b => b == 0) {
      guard bytes[offset:].iter().all(b => b == 0) else {
        fail("nonzero data after tar end marker")
      }
      guard !complete || bytes.length() - offset >= 1024 else {
        fail("missing second tar end block")
      }
      return rows
    }
    let checksum = @string.parse_int(tar_field(header[148:156]).trim(), radix=8)
    let mut total = 0
    for i, byte in header {
      total += if i >= 148 && i < 156 { 32 } else { byte.to_int() }
    }
    // GNU volume headers have a checksum but no ustar magic or size field.
    let volume = header[156] == b'V' &&
      header[257:263].iter().all(b => b == 0) &&
      header[124:136].iter().all(b => b == 0)
    guard total == checksum && (volume || header[257:262] == b"ustar") else {
      fail("invalid tar header")
    }
    let leaf = tar_field(header[:100])
    let prefix = if header[262] == 0 { tar_field(header[345:500]) } else { "" }
    let size = if volume {
      0
    } else {
      @string.parse_int(tar_field(header[124:136]).trim(), radix=8)
    }
    guard size >= 0 else { fail("negative tar member size") }
    let start = offset + 512
    let end = start + size.min(bytes.length() - start)
    let padding = ((512 - size % 512) % 512).min(bytes.length() - end)
    guard bytes[end:end + padding].iter().all(b => b == 0) else {
      fail("nonzero tar member padding")
    }
    rows.push({
      path: if prefix.is_empty() {
        leaf
      } else {
        prefix + "/" + leaf
      },
      typeflag: tar_field(header[156:157]),
      size,
      link: tar_field(header[157:257]),
      content_hex: @hex.encode(bytes[start:end]),
    })
    continue end + padding
  }
  guard !complete else { fail("missing tar end blocks") }
  rows
}

///|
fn tar_listing_name(row : StringView) -> String raise {
  guard row.contains("\\") else { return row.to_owned() }
  // GNU tar and bsdtar print high bytes as octal escapes in the C locale.
  // Leave ASCII escapes intact for the portable-name check below.
  let raw = @utf8.encode(row)
  let result = @buffer.Buffer(capacity=raw.length())
  for i = 0; i < raw.length(); {
    if raw[i:] is [b'\\', a, b, c, ..] &&
      a is (b'2'..<=b'3') &&
      b is (b'0'..<=b'7') &&
      c is (b'0'..<=b'7') {
      result.write_byte(
        ((a.to_int() - 48) * 64 + (b.to_int() - 48) * 8 + c.to_int() - 48).to_byte(),
      )
      continue i + 4
    }
    result.write_byte(raw[i])
    continue i + 1
  }
  @utf8.decode(result.to_bytes(), ignore_bom=false)
}

///|
/// Read the member order and payloads with an independent system archiver.
/// The test profile uses portable member names and never extracts to disk.
async fn read_archive_members(
  root : String,
  path : String,
) -> Array[ArchiveMember] {
  let zip = path.has_suffix(".zip")
  guard zip || path.has_suffix(".tar") else {
    fail("unknown archive format: " + path)
  }
  let infozip = zip && @async.platform is Linux
  let tool = if infozip { "unzip" } else { "tar" }
  let archive = "./" + path
  let list = run(
    tool,
    if infozip {
      ["-Z1", archive]
    } else {
      ["-tf", archive]
    },
    cwd=root,
  )
  guard list.status == 0 else {
    fail("cannot list " + path + ": " + @utf8.decode_lossy(list.stderr))
  }
  let members : Array[ArchiveMember] = []
  let names : Set[String] = Set([])
  if !zip && @async.platform is Windows {
    // Windows tar renders names in its active code page, which can lose
    // Unicode characters. Its exit status above still checks readability.
    let data = @fs.read_file(root + "/" + path).binary()
    if data.length() >= 512 &&
      (data[257:262] == b"ustar" || data[:512].iter().all(byte => byte == 0)) {
      return stored_tar_members(data)
    }
  }
  let output = @utf8.decode(list.stdout).replace_all(old="\r\n", new="\n")
  for row in output.split("\n") {
    if row.is_empty() {
      continue
    }
    let name = if infozip { row.to_owned() } else { tar_listing_name(row) }
    validate_observed_name(name, names, zip~)
    let bytes = if row.has_suffix("/") {
      b""
    } else {
      let extracted = run(
        tool,
        if infozip {
          ["-p", archive, name]
        } else {
          ["-xOf", archive, "--", name]
        },
        cwd=root,
      )
      guard extracted.status == 0 else {
        fail("cannot inspect archive member: " + name)
      }
      extracted.stdout
    }
    members.push({ path: name, content_hex: @hex.encode(bytes[:]), })
  }
  members
}

///|
fn stored_tar_members(data : Bytes) -> Array[ArchiveMember] raise {
  let names : Set[String] = Set([])
  tar_records(data, complete=true).map(record => {
    validate_observed_name(record.path, names, zip=false)
    { path: record.path, content_hex: record.content_hex, }
  })
}

///|
fn validate_observed_name(
  name : String,
  names : Set[String],
  zip~ : Bool,
) -> Unit raise {
  guard !names.contains(name) else { fail("duplicate archive member: " + name) }
  names.insert(name)
  let plain = name.strip_suffix("/").unwrap_or(name[:]).to_owned()
  let lookup = if zip {
    plain
  } else {
    plain.split("/").filter(part => part != "" && part != ".").join("/")
  }
  guard !plain.has_prefix("/") &&
    (
      safe_relative_path(lookup) ||
      (!zip && name.has_suffix("/") && lookup.is_empty())
    ) &&
    (!zip || !plain.has_prefix("-")) &&
    !plain.iter().any(c => c is ('*' | '?' | '[' | '\\')) else {
    fail("archive observation requires a literal portable member name: " + name)
  }
}
