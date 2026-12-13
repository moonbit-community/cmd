///|
priv struct JsonMember {
  source : Int32
  key : String?
  kind : JsonKind
  custom_wrap : Bool
}

///|
pub struct JsonTable {
  opening : String
  priv members : Array[JsonMember]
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
pub fn Table::json(self : Table, name : String) -> JsonTable {
  {
    opening: "{\n   " + json_key(name) + ": [\n      {",
    members: self.columns.map(column => {
      source: column.source,
      key: column.name.map(json_key),
      kind: column.json,
      custom_wrap: column.custom_wrap,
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
  for i, col in self.members {
    if i > 0 {
      row.write_char(',')
    }
    if i == 0 || col.key is Some(_) {
      row.write_char('\n')
      row.write_string(indent)
      row.write_string("         ")
    }
    let array = col.kind is (NumberArray | TextArray)
    if col.key is Some(key) {
      row.write_string(key)
      row.write_string(": ")
    } else if !array {
      row.write_char(' ')
    }
    let data = fields.get(col.source).map(field => field.data).unwrap_or(b""[:])
    if array {
      row.write_string("[\n")
      row.write_string(indent)
      row.write_string("             ")
    }
    if col.kind is Boolean {
      let yes = !data.is_empty() && !(data[0] is (b'0' | b'n' | b'N'))
      row.write_string(if yes { "true" } else { "false" })
    } else if data.is_empty() {
      row.write_string("null")
    } else if col.kind is Number || (col.kind is NumberArray && col.custom_wrap) {
      row.write_string(@utf8.decode_lossy(data))
    } else {
      row.write_string(Json::string(@utf8.decode_lossy(data)).stringify())
    }
    if array {
      row.write_char('\n')
      row.write_string(indent)
      row.write_string("         ]")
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
