///|
// Metadata budgets, independent of disk pages and retained record payloads.
const FIELD_PLAN_BYTE_LIMIT : Int32 = 65536

///|
const FIELD_PLAN_ROW_LIMIT : Int32 = 128

///|
const FIELD_PLAN_DATA_DIVISOR : Int32 = 8

///|
// Profitability threshold: shorter rows keep ordinary field traversal.
const FIELD_PLAN_MIN_ROW_BYTES : Int32 = 1024

///|
// Cache construction shares the required width pass and preserves its byte budget.
fn Snapshot::observe_table_fields(self : Snapshot, data : BytesView) -> Unit {
  let budget = if data.length() >= FIELD_PLAN_MIN_ROW_BYTES &&
    self.field_plans.length() < FIELD_PLAN_ROW_LIMIT {
    Some(
      (data.length() / FIELD_PLAN_DATA_DIVISOR).min(
        FIELD_PLAN_BYTE_LIMIT - self.field_plan_bytes,
      ),
    )
  } else {
    None
  }
  if self.separator.observe_fields(data, self.widths, budget) is Some(bytes) {
    self.field_plans[self.records - 1] = bytes
    self.field_plan_bytes += bytes.length()
  }
}

///|
async fn Snapshot::record_fields(
  self : Snapshot,
  record : Int64,
) -> Array[@layout.Field] {
  self.table_fields(record, self.record_bytes(record))
}

///|
fn Snapshot::table_fields(
  self : Snapshot,
  record : Int64,
  data : BytesView,
) -> Array[@layout.Field] {
  if data.is_empty() {
    return []
  }
  if data.length() >= FIELD_PLAN_MIN_ROW_BYTES &&
    self.field_plans.get(record) is Some(plan) {
    @layout.fields_from_plan(data, plan)
  } else {
    self.separator.table_fields(data)
  }
}
