///|
// Keep the original single-record writer as an independent fixture path.
async fn Snapshot::append(
  self : Snapshot,
  line : String,
  separator~ : String? = None,
) -> Unit {
  let bytes = @utf8.encode(line)
  let entry = Buffer(capacity=16)
  entry.write_int64_le(self.size)
  entry.write_int64_le(bytes.length().to_int64())
  self.data_writer.write(bytes)
  self.index_writer.write(entry.contents())
  self.records += 1
  self.size += bytes.length().to_int64()
  if self.table {
    for i, field in split_fields_reference(line, separator) {
      while self.widths.length() <= i {
        self.widths.push(0)
      }
      self.widths[i] = self.widths[i].max(
        @layout.display_width(field, table=true),
      )
    }
  } else {
    self.longest = self.longest.max(@layout.display_width(line))
  }
}

///|
async test "column ingest bounds independent data and index batches and defers oversized rows" {
  let _ = with_snapshot(table=true, separator=Some(":"), snapshot => {
    let pending = SpoolBatch::new()
    let lines = Array::makei(8201, i => {
      if i == 4100 {
        "x".repeat(70001) + ":tail"
      } else {
        i.to_string() + ":y"
      }
    })
    for line in lines {
      let room = snapshot.stage_record(pending, line)
      assert_true(pending.data.length() <= 65536)
      assert_true(pending.index.length() <= 65536)
      if !room {
        pending.flush(snapshot.data_writer, snapshot.index_writer)
      }
    }
    pending.flush(snapshot.data_writer, snapshot.index_writer)
    snapshot.finish()
    assert_eq(snapshot.records, lines.length().to_int64())
    for i in [0, 255, 256, 4095, 4100, 4101, 8192, 8200] {
      assert_eq(snapshot.line(i.to_int64()), lines[i])
    }
    assert_eq(snapshot.widths, [70001, 4])
    false
  })
}

///|
async test "column ingest retains complete batches before an input failure" {
  let source = @io.MemoryReader(writer => {
    @io.Utf8Writer(writer).write(
      "a:b\n".repeat(5000) + " \t\nlast\u0000hidden\npartial",
    )
    @async.sleep(1)
    fail("fixture batched input failure")
  })
  defer source.close()
  let _ = with_snapshot(table=true, separator=Some(":"), snapshot => {
    try snapshot.consume(source) catch {
      InputError(message) =>
        assert_true(message.contains("fixture batched input failure"))
      error => raise error
    } noraise {
      _ => fail("expected input error")
    }
    snapshot.finish()
    assert_eq(snapshot.records, 5001L)
    assert_eq(snapshot.line(4999L), "a:b")
    assert_eq(snapshot.line(5000L), "last")
    false
  })
}

///|
async test "column ingest rejects offset overflow before modifying pending bytes" {
  let _ = with_snapshot(table=false, separator=None, snapshot => {
    let pending = SpoolBatch::new()
    snapshot.size = 9223372036854775806L
    try snapshot.stage_record(pending, "ab") |> ignore catch {
      LayoutError(_) => ()
      error => raise error
    } noraise {
      _ => fail("expected overflow")
    }
    assert_eq(pending.data.length(), 0)
    assert_eq(pending.index.length(), 0)
    assert_eq(snapshot.records, 0L)
    false
  })
}

///|
async test "column limits preserve the unsplit field in cached plans and retain blank records at a page boundary" {
  let first = "x".repeat(65530)
  let input = @io.MemoryReader(writer => {
    @io.Utf8Writer(writer).write(first + ":ab:cd\n  \n")
  })
  defer input.close()
  let _ = with_snapshot(
    table=true,
    separator=Some(":"),
    limit=2,
    keep_empty=true,
    snapshot => {
      snapshot.consume(input)
      snapshot.finish()
      assert_eq(snapshot.records, 2L)
      assert_eq(snapshot.size, 65536L)
      assert_eq(snapshot.widths, [65530, 5])
      assert_true(snapshot.field_plans.contains(0L))
      assert_eq(snapshot.record_bytes(1L), b""[:])
      let output = @io.MemoryReader(writer => {
        let options = {
          ..@layout.TableOptions::new(),
          hide: Some(@layout.ColumnSelection::parse("1")),
        }
        assert_true(snapshot.render_table(writer, "|", options~))
      })
      defer output.close()
      assert_eq(@io.Utf8Reader(output).read_all(), "ab:cd\n\n")
      false
    },
  )
}
