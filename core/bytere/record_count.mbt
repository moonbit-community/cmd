///|
/// Count matching complete records without rebuilding the boolean dispatch for
/// each record, returning `(matching_records, complete_records)`. An incomplete
/// tail is excluded. Unsupported expressions and exhausted DFAs return None;
/// callers must use ordinary matching for the entire block in that case.
pub fn RecordMatcher::count_records(
  self : RecordMatcher,
  data : BytesView,
  separator : Byte,
) -> (Int32, Int32)? {
  guard self.record_dfa() is Ready(dfa) else { return None }
  let delimiter = Bytes::from_array([separator])
  let mut position = 0
  let mut records = 0
  let mut matched = 0
  while data[position:].find(delimiter) is Some(relative) {
    let end = position + relative
    let record = data[position:end]
    if !self.pattern.missing_literal(record) {
      match dfa.select(record) {
        Some(true) => matched += 1
        Some(false) => ()
        None => {
          self.dfa = Disabled
          return None
        }
      }
    }
    records += 1
    position = end + 1
  }
  Some((matched, records))
}
