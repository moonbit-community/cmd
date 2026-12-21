///|
async test "GNU timestamp fields keep nanoseconds and signed epoch seconds" {
  let evaluation : FindEvaluation = {
    debug: FindDebug::new(),
    outputs: { files: [], },
    batches: {},
    zone: Some(@time_zone.load(utc=true)),
  }
  let value : @fsops.FileTimestamp = { seconds: -1L, nanoseconds: 1234567, }
  for
    (format, expected) in [
      (@expression.TimeFormat::Ctime, b"Wed Dec 31 23:59:59.0012345670 1969"),
      (Epoch, b"-1.0012345670"),
      (
        Calendar("%Y-%m-%d+%T", fraction=true),
        b"1969-12-31+23:59:59.0012345670",
      ),
      (Calendar("%S", fraction=true), b"59.0012345670"),
      (Calendar("%T", fraction=true), b"23:59:59.0012345670"),
      (Calendar("%X", fraction=true), b"23:59:59.0012345670"),
      (Calendar("%c", fraction=false), b"Wed Dec 31 23:59:59 1969"),
      (Calendar("%s", fraction=false), b"-1"),
      (LiteralBytes(b"%N"), b"%N"),
      (Calendar("%%", fraction=false), b"%"),
    ] {
    assert_eq(evaluation.format_time(value, format), expected)
  }
}
