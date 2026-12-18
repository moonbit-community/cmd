///|
test "tagged and untagged checksum records select exact algorithms" {
  let md5 = "0bee89b07a248e27c83fc3d5951213c1"
  let bytes = @hex.decode(md5[:])
  let standard = ManifestFormat::new(FixedSum, Fixed(Md5))
  guard standard.parse(" MD5(payload)= \{md5}") is Some(tagged) else {
    fail("missing MD5 record")
  }
  assert_true(tagged.spec is { algorithm: Fixed(Md5), bits: 128, })
  assert_eq(tagged.name, "payload")
  assert_true(tagged.expected.matches(bytes))
  assert_true(standard.parse("SHA1 (payload) = \{md5}") is None)
  let auto = ManifestFormat::new(TaggedOnly, Crc)
  assert_true(auto.parse("\{md5}  payload") is None)
  let encoded = "MD5 (payload) = C+6JsHokjifIP8PVlRITwQ=="
  guard auto.parse(encoded[:]) is Some(record) else {
    fail("missing Base64 record")
  }
  assert_true(record.expected.matches(bytes))
  assert_true(standard.parse(encoded[:]) is None)
  assert_true(
    auto.parse("\\MD5 (a\\\\b\\nc\\r)) = \{md5}")
    is Some({ name: "a\\b\nc\r)", .. }),
  )
  assert_true(
    auto.parse(("SHA3-256 (payload) = " + "0".repeat(64))[:])
    is Some({ spec: { algorithm: Sha3, bits: 256, }, .. }),
  )
  assert_true(
    auto.parse("BLAKE2b-8 (payload) = 2e")
    is Some({ spec: { algorithm: Blake2b, bits: 8, }, .. }),
  )
  assert_true(auto.parse("BLAKE2b-7 (payload) = 2e") is None)
  let sha2 = ManifestFormat::new(Explicit, Sha2)
  assert_true(
    sha2.parse(("SHA256 (payload) = " + "0".repeat(64))[:])
    is Some({ spec: { algorithm: Fixed(Sha256), .. }, .. }),
  )
  assert_true(sha2.parse(("SHA384 (payload) = " + "0".repeat(96))[:]) is None)
}

///|
test "the first untagged record determines whether markers are filename bytes" {
  let md5 = "0bee89b07a248e27c83fc3d5951213c1"
  let reversed = ManifestFormat::new(FixedSum, Fixed(Md5))
  assert_true(reversed.parse("\{md5} payload") is Some({ name: "payload", .. }))
  assert_true(
    reversed.parse("\{md5}  payload") is Some({ name: " payload", .. }),
  )
  let normal = ManifestFormat::new(FixedSum, Fixed(Md5))
  assert_true(normal.parse("\{md5}  payload") is Some({ name: "payload", .. }))
  assert_true(normal.parse("\{md5} payload") is None)
}

///|
test "modern checksum output supports tags base64 and escaped records" {
  let spec : DigestSpec = { algorithm: Fixed(Md5), bits: 128, }
  let bytes = @hex.decode("0bee89b07a248e27c83fc3d5951213c1")
  assert_eq(
    output_record(spec, bytes, 4UL, "payload", Tagged, base64=true),
    "MD5 (payload) = C+6JsHokjifIP8PVlRITwQ==\n",
  )
  assert_eq(
    output_record(spec, bytes, 4UL, "a\\b\n", Tagged),
    "\\MD5 (a\\\\b\\n) = 0bee89b07a248e27c83fc3d5951213c1\n",
  )
  assert_eq(
    output_record(spec, bytes, 4UL, "a\\b\n", Tagged, zero=true),
    "MD5 (a\\b\n) = 0bee89b07a248e27c83fc3d5951213c1\u0000",
  )
}
