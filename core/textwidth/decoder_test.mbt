///|
test "incremental decoding preserves scalars, malformed bytes and truncated tails at every split" {
  let bytes = b"a\xe4\xb8\xad\xf0\x9f\x98\x80\xed\xa0\x80\xe2\x82"
  let expected : Array[Char?] = [
    Some('a'),
    Some('中'),
    Some('😀'),
    None,
    None,
    None,
    None,
    None,
  ]
  for split in 0..<=bytes.length() {
    let decoder = @textwidth.Decoder(Utf8)
    let seen = []
    let raw : Array[Byte] = []
    fn collect(ch : Char?, part : BytesView) {
      seen.push(ch)
      for byte in part {
        raw.push(byte)
      }
    }
    decoder.feed(bytes[:split], collect)
    for i in split..<bytes.length() {
      decoder.feed(bytes[i:i + 1], collect)
    }
    decoder.feed(b"", collect, eof=true)
    assert_eq(seen, expected)
    assert_eq(Bytes::from_array(raw), bytes)
  }
}

///|
test "only a viable UTF-8 prefix waits for more input" {
  for
    (bytes, expected) in [
      (b"\xc2\x80", '\u0080'),
      (b"\xe0\xa0\x80", '\u0800'),
      (b"\xed\x9f\xbf", '\ud7ff'),
      (b"\xf0\x90\x80\x80", '\u{10000}'),
      (b"\xf4\x8f\xbf\xbf", '\u{10ffff}'),
    ] {
    for end in 1..<bytes.length() {
      assert_eq(@textwidth.Utf8.next(bytes[:end], 0, eof=false), (None, 0))
      assert_eq(@textwidth.Utf8.next(bytes[:end], 0), (None, 1))
    }
    assert_eq(@textwidth.Utf8.next(bytes, 0), (Some(expected), bytes.length()))
  }
  for
    bytes in [
      b"\x80", b"\xc0", b"\xe0\x9f", b"\xed\xa0", b"\xf0\x8f", b"\xf4\x90", b"\xf5",
      b"\xe1\x80x",
    ] {
    assert_eq(@textwidth.Utf8.next(bytes, 0, eof=false), (None, 1))
  }
}

///|
test "a broken prefix emits each pending byte and resumes at the next scalar" {
  let decoder = @textwidth.Decoder(Utf8)
  let seen : Array[(Char?, Bytes)] = []
  fn consume(ch : Char?, bytes : BytesView) {
    seen.push((ch, bytes.to_owned()))
  }
  decoder.feed(b"-\xf0\x9f"[1:], consume)
  decoder.feed(b"", consume)
  assert_true(seen.is_empty())
  decoder.feed(b"-\xc3\xa9x-"[1:4], consume, eof=true)
  assert_eq(seen, [
    (None, b"\xf0"),
    (None, b"\x9f"),
    (Some('é'), b"\xc3\xa9"),
    (Some('x'), b"x"),
  ])
}

///|
test "C bytes keep high bytes separate and blank classification excludes nonbreaking spaces" {
  assert_eq(@textwidth.CBytes.next(b"\xc3\xa9", 0), (Some('Ã'), 1))
  for ch in ['\t', ' ', '\u2003', '\u3000'] {
    assert_true(@textwidth.is_blank(Some(ch)))
  }
  for ch in [None, Some('\n'), Some('\u00a0'), Some('\u2007'), Some('\u202f')] {
    assert_false(@textwidth.is_blank(ch))
  }
  assert_eq(@textwidth.cells(None, fallback=-1), -1)
}

///|
test "narrow ambiguous characters, combining marks and wide characters use the selected scalar widths" {
  for
    (ch, width) in [
      ('¡', 1),
      ('中', 2),
      ('\u0301', 0),
      ('\u0000', 0),
      ('\r', 7),
    ] {
    assert_eq(@textwidth.cells(Some(ch), fallback=7), width)
  }
}
