///|
pub struct JsonTable {
  opening : String
  priv members : Array[(Int32, String)]
}

///|
fn json_key(name : String) -> String {
  let lower = StringBuilder()
  for ch in name {
    lower.write_char(
      if ch >= 'A' && ch <= 'Z' {
        (ch.to_int() + 32).to_char().unwrap()
      } else {
        ch
      },
    )
  }
  Json::string(lower.to_string()).stringify()
}

///|
pub fn Table::json(
  self : Table,
  name : String,
  names : Array[String],
) -> JsonTable {
  {
    opening: "{\n   " + json_key(name) + ": [\n      {",
    members: self.columns.map(column => {
      (column.source, "         " + json_key(names[column.label]) + ": ")
    }),
  }
}

///|
pub fn JsonTable::record(
  self : JsonTable,
  fields : Array[Field],
  depth~ : Int32 = 0,
  children~ : Bool = false,
) -> String {
  let row = StringBuilder()
  let indent = "      ".repeat(depth)
  for i, (source, key) in self.members {
    if i == 0 {
      row.write_char('\n')
    } else {
      row.write_string(",\n")
    }
    row.write_string(indent)
    row.write_string(key)
    if fields.get(source) is Some(field) && !field.data.is_empty() {
      let value = @utf8.decode_lossy(field.data)
      row.write_string(Json::string(value).stringify())
    } else {
      row.write_string("null")
    }
  }
  if children {
    if !self.members.is_empty() {
      row.write_char(',')
    }
    row.write_char('\n')
    row.write_string(indent)
    row.write_string("         \"children\": [\n")
    row.write_string(indent)
    row.write_string("            {")
  } else {
    if self.members.is_empty() {
      row.write_char('\n')
    }
    row.write_char('\n')
    row.write_string(indent)
    row.write_string("      }")
  }
  row.to_string()
}
