///|
priv struct ManifestRecord {
  spec : DigestSpec
  expected : Expected
  name : String
}

///|
priv enum Expected {
  Hex(Bytes)
  Base64(StringView)
}

///|
fn Expected::matches(self : Expected, actual : Bytes) -> Bool {
  match self {
    Hex(bytes) => bytes == actual
    // GNU compares the canonical text, including unused bits before padding.
    Base64(text) => @base64.encode(actual[:])[:] == text
  }
}

///|
priv enum ManifestKind {
  TaggedOnly
  Explicit
  FixedSum
}

///|
priv enum Layout {
  Undecided
  Marked
  Reversed
}

///|
// A tag can change the width of later untagged records, even in another
// manifest. Filename markers also keep their first interpretation.
priv struct ManifestFormat {
  kind : ManifestKind
  mut spec : DigestSpec
  mut layout : Layout
}

///|
fn ManifestFormat::new(
  kind : ManifestKind,
  algorithm : Digest,
) -> ManifestFormat {
  {
    kind,
    spec: { algorithm, bits: algorithm.default_bits(), },
    layout: Undecided,
  }
}

///|
fn tag_width(value : StringView) -> Int32? {
  let (digits, base) = if value.has_prefix("0x") || value.has_prefix("0X") {
    (value[2:], 16)
  } else if value.has_prefix("0") {
    (value, 8)
  } else {
    (value, 10)
  }
  guard digits.iter().all(c => c.is_ascii_hexdigit()) else { return None }
  Some(@string.parse_int(digits, radix=base)) catch {
    _ => None
  }
}

///|
fn expected_digest(
  value : StringView,
  bits : Int32,
  fixed_sum : Bool,
) -> Expected? {
  let size = bits / 8
  // Base64 takes precedence when both encodings have the same length.
  if !fixed_sum && value.length() == (size + 2) / 3 * 4 {
    let padding = (3 - size % 3) % 3
    let end = value.length() - padding
    guard value[:end]
      .iter()
      .all(c => {
        c.is_ascii_alphabetic() || c.is_ascii_digit() || c is ('+' | '/')
      }) &&
      value[end:].iter().all(c => c == '=') else {
      return None
    }
    return Some(Base64(value))
  }
  guard value.length() == bits / 4 else { return None }
  Some(Hex(@hex.decode(value))) catch {
    _ => None
  }
}

///|
fn inferred_bits(value : StringView) -> Int32 {
  if value.iter().all(c => c.is_ascii_hexdigit()) {
    return value.length() * 4
  }
  let padding = if value.has_suffix("==") {
    2
  } else if value.has_suffix("=") {
    1
  } else {
    0
  }
  (value.length() / 4 * 3 - padding) * 8
}

///|
fn ManifestFormat::parse(
  self : ManifestFormat,
  line : StringView,
) -> ManifestRecord? {
  let trimmed = line.trim_start(chars=" \t")
  let escaped = trimmed.has_prefix("\\")
  let record = if escaped { trimmed[1:] } else { trimmed }
  guard self.select_algorithm(record) else { return None }
  let algorithm = self.spec.algorithm
  if record.strip_prefix(algorithm.label()[:]) is Some(rest) {
    let (bits, suffix) = if !(self.kind is FixedSum) &&
      rest.strip_prefix("-") is Some(width) {
      let end = width.find_by(c => c is (' ' | '(')).unwrap_or(width.length())
      guard tag_width(width[:end]) is Some(n) && algorithm.supports_bits(n) else {
        return None
      }
      (n, width[end:])
    } else {
      (algorithm.default_bits(), rest)
    }
    self.spec = { algorithm, bits, }
    if suffix.strip_prefix(" ").unwrap_or(suffix).strip_prefix("(")
      is Some(fields) {
      return self.parse_tagged(fields, escaped)
    }
  }
  guard !(self.kind is TaggedOnly) else { return None }
  self.parse_untagged(record, escaped)
}

///|
// Explicit SHA2 follows the first fixed SHA2 tag, even on a bad line.
fn ManifestFormat::select_algorithm(
  self : ManifestFormat,
  record : StringView,
) -> Bool {
  if !(self.kind is TaggedOnly || self.spec.algorithm is Sha2) {
    return true
  }
  let end = record
    .find_by(c => c is (' ' | '\t' | '(' | '-'))
    .unwrap_or(record.length())
  let tag = record[:end]
  let found = named_digests.iter().find_first(pair => pair.1.label()[:] == tag)
  guard found is Some((_, algorithm)) && !algorithm.legacy() else {
    return !(self.kind is TaggedOnly)
  }
  if self.kind is TaggedOnly ||
    algorithm is (Sha224 | Sha384 | Fixed(Sha256 | Sha512)) {
    self.spec = { algorithm, bits: algorithm.default_bits(), }
  }
  true
}

///|
fn ManifestFormat::parse_tagged(
  self : ManifestFormat,
  fields : StringView,
  escaped : Bool,
) -> ManifestRecord? {
  guard fields.rev_find(")") is Some(close) else { return None }
  let tail = fields[close + 1:].trim_start(chars=" \t")
  guard tail.strip_prefix("=") is Some(digest) else { return None }
  let value = digest.trim_start(chars=" \t")
  guard expected_digest(value, self.spec.bits, self.kind is FixedSum)
    is Some(expected) else {
    return None
  }
  finish_record(self.spec, expected, fields[:close], escaped)
}

///|
fn ManifestFormat::parse_untagged(
  self : ManifestFormat,
  record : StringView,
  escaped : Bool,
) -> ManifestRecord? {
  let algorithm = self.spec.algorithm
  guard record.find_by(c => c is (' ' | '\t')) is Some(end) &&
    end + 1 < record.length() else {
    return None
  }
  let value = record[:end]
  if algorithm is (Sha2 | Sha3 | Blake2b) {
    guard value.length() <= algorithm.default_bits() / 4 else { return None }
    let bits = inferred_bits(value)
    guard algorithm.supports_bits(bits) else { return None }
    self.spec = { algorithm, bits, }
  }
  guard expected_digest(value, self.spec.bits, self.kind is FixedSum)
    is Some(expected) else {
    return None
  }
  let name = record[end + 1:]
  let marked = name.length() > 1 && name[0] is (' ' | '*')
  match self.layout {
    Undecided => self.layout = if marked { Marked } else { Reversed }
    Marked if !marked => return None
    _ => ()
  }
  finish_record(
    self.spec,
    expected,
    if self.layout is Marked {
      name[1:]
    } else {
      name
    },
    escaped,
  )
}

///|
fn finish_record(
  spec : DigestSpec,
  expected : Expected,
  encoded : StringView,
  escaped : Bool,
) -> ManifestRecord? {
  guard !encoded.is_empty() && !encoded.contains("\u0000") else { return None }
  let name = if escaped {
    guard decode_filename(encoded) is Some(name) else { return None }
    name
  } else {
    encoded.to_owned()
  }
  Some({ spec, expected, name, })
}
