///|
priv struct SortInput {
  specs : Array[KeySpec]
  global : Modifiers
  separator : Byte?
  seed : Bytes
  mut sequence : Int64
  mut retained : Int64
  mut entries : Array[Entry]
}

///|
fn SortInput::entry(self : SortInput, record : BytesView) -> Entry {
  let entry = @order.make_entry(
    record.to_owned(),
    self.sequence,
    self.specs,
    self.global,
    self.separator,
    seed=self.seed,
  )
  self.sequence += 1
  entry
}

///|
fn SortInput::admit(self : SortInput, entry : Entry) -> Unit {
  self.entries.push(entry)
  self.retained += entry_cost(entry)
}

///|
// Consume the complete in-memory batch without an asynchronous call per record.
// An entry that crosses the run budget remains owned while the old run spills.
fn SortInput::batch(
  self : SortInput,
  batch : @stream.RecordBatch,
  limit : Int64,
) -> Entry? {
  let mut pending = None
  batch.each_while((record, _) => {
    let entry = self.entry(record)
    if !self.entries.is_empty() && entry_cost(entry) > limit - self.retained {
      pending = Some(entry)
      false
    } else {
      self.admit(entry)
      true
    }
  })
  |> ignore
  pending
}

///|
async fn check_source(
  path : String,
  delimiter : Byte,
  specs : Array[KeySpec],
  global : Modifiers,
  separator : Byte?,
  seed : Bytes,
  unique~ : Bool,
  stable~ : Bool,
  diagnose~ : Bool,
) -> Int32 {
  let mut previous : Entry? = None
  let mut number = 0L
  let ordered = scan_source(path, delimiter, batch => {
    while batch.next() is Some(line) {
      number += 1
      let entry = @order.make_entry(
        line.data.to_owned(),
        number,
        specs,
        global,
        separator,
        seed~,
      )
      if previous is Some(old) {
        let order = @order.compare_entries(
          old,
          entry,
          specs,
          global,
          !unique && !stable,
        )
        if order > 0 || (unique && order == 0) {
          if diagnose {
            @stdio.stderr.text.write("sort: \{path}:\{number}: disorder: ")
            @stdio.stderr.write(entry.record)
            @stdio.stderr.write([delimiter])
          }
          return false
        }
      }
      previous = Some(entry)
    }
    true
  })
  if ordered {
    0
  } else {
    1
  }
}
