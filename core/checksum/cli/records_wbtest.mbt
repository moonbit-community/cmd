///|
fn parse_record(algorithm : Algorithm, line : String) -> (String, String)? {
  let format = ManifestFormat::new(FixedSum, Fixed(algorithm))
  format.layout = Marked
  guard format.parse(line[:]) is Some({ expected: Hex(digest), name, .. }) else {
    return None
  }
  Some((@hex.encode(digest), name))
}

///|
test "checksum records preserve escaped filenames and markers" {
  let digest = "900150983cd24fb0d6963f7d28e17f72"
  let spec : DigestSpec = { algorithm: Fixed(Md5), bits: 128, }
  let bytes = @hex.decode(digest[:])
  assert_eq(
    output_record(spec, bytes, 3UL, "payload", Untagged(binary=false)),
    digest + "  payload\n",
  )
  assert_eq(
    output_record(spec, bytes, 3UL, "payload", Untagged(binary=true)),
    digest + " *payload\n",
  )
  let name = "a\\b\nc\r"
  let record = output_record(spec, bytes, 3UL, name, Untagged(binary=false))
  assert_eq(record, "\\" + digest + "  a\\\\b\\nc\\r\n")
  assert_eq(
    parse_record(Md5, record[:record.length() - 1].to_owned()),
    Some((digest, name)),
  )
  assert_eq(
    output_record(spec, bytes, 3UL, name, Untagged(binary=false), zero=true),
    digest + "  " + name + "\u0000",
  )
}

///|
test "checksum parser checks algorithm length syntax and invalid escapes" {
  let digest = "900150983cd24fb0d6963f7d28e17f72"
  assert_eq(
    parse_record(Md5, digest.to_upper() + " *payload"),
    Some((digest, "payload")),
  )
  assert_eq(parse_record(Sha1, digest + "  payload"), None)
  assert_eq(parse_record(Md5, digest + " ?payload"), None)
  assert_eq(parse_record(Md5, digest + "  "), None)
  assert_eq(parse_record(Md5, "\\" + digest + "  bad\\q"), None)
  assert_eq(parse_record(Md5, digest + "  nul\u0000name"), None)
}
