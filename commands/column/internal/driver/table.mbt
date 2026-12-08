///|
const TABLE_BATCH_SIZE : Int32 = 65536

///|
priv enum TableBatch {
  Full
  MissingPage(Int64)
  Finished
}

///|
priv struct TableRenderer {
  snapshot : Snapshot
  table : @layout.Table
  separator : Bytes
  mut record : Int64
  mut row : @layout.Row?
}

///|
fn TableRenderer::fill(
  self : TableRenderer,
  output : @buffer.Buffer,
) -> TableBatch {
  while output.length() < TABLE_BATCH_SIZE {
    match self.row {
      Some(row) => {
        if !row.fill(output, limit=TABLE_BATCH_SIZE) {
          return Full
        }
        self.record += 1
        self.row = None
      }
      None => {
        if self.record == self.snapshot.records {
          return Finished
        }
        guard self.snapshot.cached_record_bytes(self.record) is Some(data) else {
          return MissingPage(self.record)
        }
        self.row = Some(
          self.snapshot.table_row(
            self.table,
            data,
            self.separator,
            if data.length() >= 1024 {
              self.snapshot.field_plans.get(self.record)
            } else {
              None
            },
          ),
        )
      }
    }
  }
  Full
}

///|
async fn Snapshot::render_table(
  self : Snapshot,
  output : &@io.BinaryWriter,
  output_separator : String,
  options~ : @layout.TableOptions = @layout.TableOptions::new(),
  json_name? : String,
) -> Bool {
  if self.records == 0L {
    return true
  }
  let table = @layout.Table::new(self.widths, options, profile=self.profile)
  if self.widths.is_empty() && options.names.unwrap_or([]).is_empty() {
    return false
  }
  if json_name is Some(name) {
    let json = table.json(name, options.names.unwrap())
    output.write(@utf8.encode(json.opening))
    for record = 0L; record < self.records; record = record + 1 {
      if record > 0 {
        output.write(b",{")
      }
      let data = self.record_bytes(record)
      let fields = self.table_fields(data, self.field_plans.get(record))
      output.write(@utf8.encode(json.record(fields)))
    }
    output.write(b"\n   ]\n}\n")
    return true
  }
  let separator = @utf8.encode(output_separator)
  let header = table.heading(separator)
  let renderer : TableRenderer = {
    snapshot: self,
    table,
    separator,
    record: if header is Some(_) {
      -1L
    } else {
      0L
    },
    row: header,
  }
  let batch = @buffer.Buffer(capacity=TABLE_BATCH_SIZE)
  for ;; {
    match renderer.fill(batch) {
      MissingPage(record) =>
        renderer.row = Some(
          self.table_row(
            table,
            self.record_bytes(record),
            renderer.separator,
            self.field_plans.get(record),
          ),
        )
      Full => {
        let bytes = batch.to_bytes()
        batch.reset()
        output.write(bytes)
      }
      Finished => {
        if !batch.is_empty() {
          output.write(batch.to_bytes())
        }
        break true
      }
    }
  }
}
