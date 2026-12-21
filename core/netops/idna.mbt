///|
priv enum IdnaMapping {
  Valid
  Ignored
  Disallowed
  Std3Valid
  Mapped(String)
  Deviation(String)
  Std3Mapped(String)
}

///|
priv enum IdnaCategory {
  Valid
  ContextJ
  ContextO
  Disallowed
  Unassigned
}

///|
priv enum IdnaBidi {
  Left
  Right
  ArabicRight
  EuropeanNumber
  ArabicNumber
  EuropeanSeparator
  CommonSeparator
  EuropeanTerminator
  OtherNeutral
  BoundaryNeutral
  NonspacingMark
  Other
}

///|
priv enum IdnaJoining {
  NonJoining
  Left
  Right
  Dual
  Transparent
}

///|
pub(all) suberror HostNameError {
  InvalidName
}

///|
fn[T] idna_range(
  ranges : FixedArray[(Int32, Int32, T)],
  code : Int32,
  fallback : T,
) -> T {
  match
    ranges.binary_search_by(range => {
      if range.1 < code {
        -1
      } else if range.0 > code {
        1
      } else {
        0
      }
    }) {
    Ok(index) => ranges[index].2
    Err(_) => fallback
  }
}

///|
fn idna_mapping(character : Char) -> IdnaMapping {
  idna_range(idna_mappings, character.to_int(), IdnaMapping::Disallowed)
}

///|
fn idna_category(character : Char) -> IdnaCategory {
  // The pinned libidn2 2.3.7 profile retains U+19DA as PVALID. A complete
  // comparison with Unicode 15 derived properties found this one difference.
  if character.to_int() == 0x19da {
    IdnaCategory::Valid
  } else {
    idna_range(idna_categories, character.to_int(), IdnaCategory::Unassigned)
  }
}

///|
fn idna_properties(character : Char) -> (Int32, Bool, IdnaBidi) {
  idna_range(
    idna_unicode_properties,
    character.to_int(),
    (0, false, IdnaBidi::Other),
  )
}

///|
fn idna_joining(character : Char) -> IdnaJoining {
  idna_range(idna_joining_types, character.to_int(), IdnaJoining::NonJoining)
}

///|
fn idna_decode(label : String) -> String raise HostNameError {
  guard label.length() > 4 else { raise InvalidName }
  guard label
    .iter()
    .all(character => {
      character is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '_')
    }) else {
    raise InvalidName
  }
  let payload = label[4:]
  if payload.rev_find("-") is Some(index) &&
    (index == 0 || index + 1 == payload.length()) {
    raise InvalidName
  }
  let decoded = @punycode.decode(payload) catch { _ => raise InvalidName }
  guard decoded.iter().count() <= 63 else { raise InvalidName }
  decoded
}

///|
fn idna_encode(label : String) -> String raise HostNameError {
  let output = StringBuilder(capacity=label.length() + 4)
  output.write_string("xn--")
  ignore(@punycode.encode_to(label, output) catch { _ => raise InvalidName })
  output.to_string()
}

///|
fn idna_map_host(
  host : String,
  transitional : Bool,
) -> String raise HostNameError {
  let mapped = StringBuilder()
  let mut count = 0
  for character in host {
    let replacement = match idna_mapping(character) {
      Ignored => continue
      Disallowed => raise InvalidName
      Valid | Std3Valid => None
      Deviation(_) if !transitional => None
      Mapped(value) | Std3Mapped(value) | Deviation(value) => Some(value)
    }
    if replacement is Some(value) {
      mapped.write_string(value)
      count += value.iter().count()
    } else {
      mapped.write_char(character)
      count += 1
    }
    // libidn2 bounds mapped codepoints before NFC and encoded DNS lengths.
    guard count < 255 else { raise InvalidName }
  }
  @normalization.nfc(mapped.to_string())
}

///|
fn idna_convert_pass(
  host : String,
  transitional : Bool,
) -> String raise HostNameError {
  let mapped = idna_map_host(host, transitional)
  let encoded : Array[String] = []
  for part in mapped.split(".") {
    let label = part.to_owned()
    let ace = label.has_prefix("xn--")
    let unicode = if ace {
      let decoded = idna_decode(label)
      guard @normalization.nfc(decoded) == decoded else { raise InvalidName }
      decoded
    } else {
      label
    }
    let characters = unicode.iter().to_array()
    idna_basic_label(characters, transitional && !ace)
    let ascii = if !ace &&
      characters.iter().all(character => character.to_int() < 128) {
      label
    } else {
      if !transitional {
        idna_nontransitional_label(characters)
      }
      let result = idna_encode(unicode)
      if ace {
        guard result == label else { raise InvalidName }
      } else {
        guard idna_decode(result) == unicode else { raise InvalidName }
      }
      result
    }
    guard ascii.length() <= 63 else { raise InvalidName }
    encoded.push(ascii)
  }
  let name = encoded.join(".")
  guard name.length() <= (if name.has_suffix(".") { 254 } else { 253 }) else {
    raise InvalidName
  }
  name
}

///|
pub fn idna_host(host : String) -> String raise HostNameError {
  idna_convert_pass(host, false) catch {
    _ => idna_convert_pass(host, true)
  }
}
