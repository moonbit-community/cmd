///|
async test "legacy and core timers at the same deadline both resume" {
  @current.with_timeout(2000, () => {
    @current.with_task_group() <| group => {
      let deadline = @current.now() + 50L
      let mut resumed = 0
      for _ in 0..<32 {
        group.spawn_bg(() => {
          @async.sleep((deadline - @current.now()).to_int().max(1))
          resumed += 1
        })
        group.spawn_bg(() => {
          @current.sleep((deadline - @current.now()).to_int().max(1))
          resumed += 1
        })
      }
      group.add_defer(() => assert_eq(resumed, 64))
    }
  })
}

///|
async test "legacy scanner reports an empty line and no extra record after the final delimiter" {
  let reader = @io.MemoryReader(writer => writer.write(b"one\n\n"))
  defer reader.close()
  let scanner = @stream.LineScanner::new(reader)
  assert_eq(scanner.next(), Some({ data: b"one", terminated: true, }))
  assert_eq(scanner.next(), Some({ data: b"", terminated: true, }))
  assert_eq(scanner.next(), None)
}

///|
async test "line scanner preserves records across refills and custom delimiters" {
  let long_line = Bytes::make(@stream.chunk_size * 2 + 7, b'x')
  let reader = @binary.MemoryReader(writer => {
    writer.write(b"a\x00\x00")
    writer.write(long_line)
    writer.write(b"\x00tail")
  })
  defer reader.close()
  let scanner = @stream.LineScanner::from_binary(reader, delimiter=b'\x00')
  let first = scanner.next()
  assert_eq(first, Some({ data: b"a", terminated: true, }))
  assert_eq(scanner.next(), Some({ data: b"", terminated: true, }))
  assert_eq(scanner.next(), Some({ data: long_line, terminated: true, }))
  assert_eq(scanner.next(), Some({ data: b"tail", terminated: false, }))
  assert_eq(scanner.next(), None)
  assert_eq(scanner.next(), None)
  assert_eq(first, Some({ data: b"a", terminated: true, }))
}
