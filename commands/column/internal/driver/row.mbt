///|
fn Snapshot::table_row(
  self : Snapshot,
  table : @layout.Table,
  data : BytesView,
  separator : Bytes,
  plan : Bytes?,
) -> @layout.Row {
  table.row(self.table_fields(data, plan), separator)
}

///|
fn Snapshot::table_fields(
  self : Snapshot,
  data : BytesView,
  plan : Bytes?,
) -> Array[@layout.Field] {
  match plan {
    Some(plan) => @layout.fields_from_plan(data, plan)
    None => self.separator.table_fields(data)
  }
}
