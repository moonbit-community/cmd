///|
fn Snapshot::table_row(
  self : Snapshot,
  table : @layout.Table,
  data : BytesView,
  separator : Bytes,
  plan : Bytes?,
  walk~ : @layout.TreeWalk? = None,
) -> @layout.Row {
  let fields = self.table_fields(data, plan)
  if walk is Some(walk) {
    walk.decorate(fields, profile=self.profile)
  }
  table.row(fields, separator)
}

///|
async fn Snapshot::record_fields(
  self : Snapshot,
  record : Int64,
) -> Array[@layout.Field] {
  self.table_fields(self.record_bytes(record), self.field_plans.get(record))
}

///|
fn Snapshot::table_fields(
  self : Snapshot,
  data : BytesView,
  plan : Bytes?,
) -> Array[@layout.Field] {
  if data.is_empty() {
    return []
  }
  match plan {
    Some(plan) => @layout.fields_from_plan(data, plan)
    None => self.separator.table_fields(data)
  }
}
