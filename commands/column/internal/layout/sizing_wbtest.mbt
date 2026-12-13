///|
test "wrapped rows resume inside Unicode separators and final padding at every batch size" {
  let opts = {
    ..TableOptions::new(),
    wrap: Some(ColumnSelection::parse("2")),
    maxout: true,
  }
  let table = Table::new([2, 8], opts, profile=Utf8)
  let delimiter = Separator::new(Some(":"), profile=Utf8)
  let fields = delimiter.table_fields(b"ab:12345678"[:])
  let separator = @utf8.encode("界")
  let sizer = table.sizer(7, separator).unwrap()
  sizer.observe(fields, depth=0)
  sizer.finish()
  for limit in [1, 2, 7, 65536] {
    let row = table.row(fields, separator)
    let all = @buffer.Buffer()
    let chunk = @buffer.Buffer()
    for ;; {
      let done = row.fill(chunk, limit~)
      assert_true(chunk.length() <= limit)
      all.write_bytesview(chunk.to_bytes())
      chunk.reset()
      if done {
        break
      }
    }
    assert_eq(
      @utf8.decode_lossy(all.to_bytes()),
      "ab界123\n  界456\n  界78 \n",
    )
    assert_eq(row.lines, 3)
  }
}

///|
test "maxout distributes a large width without constructing a padded record" {
  let table = Table::new(
    [1, 1],
    { ..TableOptions::new(), maxout: true, },
    profile=CBytes,
  )
  let fields = Separator::new(None).table_fields(b"a b"[:])
  let sizer = table.sizer(1000000000, b"|").unwrap()
  sizer.observe(fields, depth=0)
  sizer.finish()
  assert_eq(table.columns[0].width, 499999999)
  assert_eq(table.columns[1].width, 500000000)
  let row = table.row(fields, b"|")
  let bytes = @buffer.Buffer()
  assert_false(row.fill(bytes, limit=7))
  assert_eq(bytes.to_bytes(), b"a      ")
}
