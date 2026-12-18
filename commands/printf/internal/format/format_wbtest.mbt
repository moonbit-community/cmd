///|
test "hex and quote conversions retain missing reuse and fatal output prefix" {
  let context : Context = {
    out: [],
    args: ["0", "two words", "1.5", "nan", "-nan", "-nan"],
    arg_index: 0,
    messages: [],
    exit_error: false,
    stop: false,
    fatal: None,
  }
  scan_format(context, "[%a][%q][%a][%+a][% a][%A]".iter().collect())
  assert_eq(
    Bytes::from_array(context.out),
    b"[0x0p+0]['two words'][0xcp-3][+nan][-nan][-NAN]",
  )
  assert_true(context.fatal is None)
  let invalid : Context = {
    out: [],
    args: ["unused"],
    arg_index: 0,
    messages: [],
    exit_error: false,
    stop: false,
    fatal: None,
  }
  scan_format(invalid, "prefix:%10q".iter().collect())
  assert_eq(Bytes::from_array(invalid.out), b"prefix:")
  assert_eq(
    invalid.fatal,
    Some("printf: %10q: invalid conversion specification"),
  )
}
