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
  walk : @layout.TreeWalk?
  header_interval : Int64
  mut page_lines : Int64
  mut heading : Bool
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
        if self.heading {
          self.page_lines = 0L
          self.heading = false
        } else {
          self.page_lines += row.lines.to_int64()
        }
        self.row = None
      }
      None => {
        if self.record == self.snapshot.records {
          return Finished
        }
        if self.header_interval > 0 && self.page_lines >= self.header_interval {
          self.heading = true
          self.row = self.table.heading(self.separator)
          continue
        }
        let record = if self.walk is Some(walk) {
          walk.next().unwrap().to_int64()
        } else {
          self.record
        }
        self.record += 1
        guard self.snapshot.cached_record_bytes(record) is Some(data) else {
          return MissingPage(record)
        }
        self.row = Some(
          self.snapshot.table_row(
            self.table,
            data,
            self.separator,
            if data.length() >= FIELD_PLAN_MIN_ROW_BYTES {
              self.snapshot.field_plans.get(record)
            } else {
              None
            },
            walk=self.walk,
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
  header_interval~ : Int32 = 0,
  width~ : Int32 = 0,
) -> Bool {
  if self.records == 0L {
    return true
  }
  let table = @layout.Table::new(
    self.widths,
    options,
    profile=self.profile,
    width~,
  )
  if self.widths.is_empty() &&
    options.definitions.map(d => d.count()).unwrap_or(0) == 0 {
    return false
  }
  let tree = if table.tree_builder(text=json_name is None) is Some(builder) {
    for record = 0L; record < self.records; record = record + 1 {
      builder.add(self.record_fields(record))
    }
    Some(builder.finish())
  } else {
    None
  }
  let walk = tree.map(t => t.walk())
  if json_name is Some(name) {
    let json = table.json(name)
    output.write(@utf8.encode(json.opening))
    let mut previous_depth = -1
    for record = 0L; record < self.records; record = record + 1 {
      let (index, depth, children) = if walk is Some(walk) {
        let index = walk.next().unwrap()
        (index.to_int64(), walk.depth(), walk.has_children())
      } else {
        (record, 0, false)
      }
      if previous_depth >= depth {
        close_json_parents(output, previous_depth, depth)
        output.write(b",{")
      }
      output.write(
        @utf8.encode(json.record(self.record_fields(index), depth~, children~)),
      )
      previous_depth = depth
    }
    close_json_parents(output, previous_depth, 0)
    output.write(b"\n   ]\n}\n")
    return true
  }
  let separator = @utf8.encode(output_separator)
  if table.sizer(width, separator) is Some(sizer) {
    let measuring = tree.map(t => t.walk())
    for record = 0L; record < self.records; record = record + 1 {
      let (index, depth) = if measuring is Some(cursor) {
        (cursor.next().unwrap().to_int64(), cursor.depth())
      } else {
        (record, 0)
      }
      sizer.observe(self.record_fields(index), depth~)
    }
    sizer.finish()
  }
  let header = table.heading(separator)
  let interval = if header is Some(_) && !table.has_tree() {
    header_interval.to_int64()
  } else {
    0L
  }
  let renderer : TableRenderer = {
    snapshot: self,
    table,
    separator,
    walk,
    header_interval: interval,
    page_lines: 0L,
    heading: header is Some(_),
    record: 0L,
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
            walk~,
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

///|
async fn close_json_parents(
  output : &@io.BinaryWriter,
  from : Int32,
  to : Int32,
) -> Unit {
  for depth = from; depth > to; depth = depth - 1 {
    let indent = "      ".repeat(depth)
    output.write(@utf8.encode("\n" + indent + "   ]\n" + indent + "}"))
  }
}
