///|
pub(all) enum ColumnDefinitions {
  Names(Array[String])
  Properties(Array[ColumnProperty])
}

///|
pub fn ColumnDefinitions::count(self : ColumnDefinitions) -> Int32 {
  match self {
    Names(names) => names.length()
    Properties(columns) => columns.length()
  }
}

///|
#derive(Eq, Hash)
priv enum Attribute {
  Clipped
  Tree
  Right
  Strict
  NoExtremes
  Hidden
  Wrapped
}

///|
priv enum JsonKind {
  Text
  Number
  Boolean
  TextArray
  NumberArray
}

///|
pub struct ColumnProperty {
  priv name : String?
  priv hint : Double
  priv flags : Set[Attribute]
  priv json : JsonKind
  priv custom_wrap : Bool
}

///|
fn ColumnProperty::named(name : String?) -> ColumnProperty {
  { name, hint: 0.0, flags: Set([]), json: Text, custom_wrap: false, }
}

///|
pub fn ColumnProperty::parse(spec : String) -> ColumnProperty {
  let mut name = None
  let mut hint = 0.0
  let flags : Set[Attribute] = Set([])
  let mut json = Text
  let mut custom_wrap = false
  let mut start = 0
  while start < spec.length() {
    if spec[start] == ',' {
      start += 1
      continue
    }
    let mut equal = -1
    let mut quoted = false
    let mut end = start
    while end < spec.length() {
      match spec[end] {
        '"' => quoted = !quoted
        '=' if !quoted && equal < 0 && end > start => equal = end
        ',' if !quoted && spec[end - 1] != '\\' => break
        _ => ()
      }
      end += 1
    }
    guard !quoted else { break }
    let key = spec[start:if equal < 0 { end } else { equal }]
    let value = if equal < 0 {
      None
    } else {
      Some(spec[equal + 1:end].to_owned())
    }
    if "trunc".has_prefix(key) {
      flags.insert(Clipped)
    } else if "tree".has_prefix(key) {
      flags.insert(Tree)
    } else if "right".has_prefix(key) {
      flags.insert(Right)
    } else if "strictwidth".has_prefix(key) {
      flags.insert(Strict)
    } else if "noextremes".has_prefix(key) {
      flags.insert(NoExtremes)
    } else if "hidden".has_prefix(key) {
      flags.insert(Hidden)
    } else if "wrap".has_prefix(key) {
      flags.insert(Wrapped)
    } else if "wrapnl".has_prefix(key) || "wrapzero".has_prefix(key) {
      flags.insert(Wrapped)
      custom_wrap = true
    } else if value is Some(text) {
      if "json".has_prefix(key) {
        if "string".has_prefix(text) {
          json = Text
        } else if "number".has_prefix(text) || "float".has_prefix(text) {
          json = Number
        } else if "array-string".has_prefix(text) {
          json = TextArray
        } else if "array-number".has_prefix(text) {
          json = NumberArray
        } else if "boolean".has_prefix(text) {
          json = Boolean
        }
      } else if "width".has_prefix(key) {
        let (parsed, used, range_error) = @numfmt.parse_prefix(text, Binary64)
        if used == 0 || range_error {
          // The property reader stops before applying its accumulated flags.
          flags.clear()
          break
        }
        hint = match parsed {
          Finite(false, significand, exponent) =>
            @math.scalbn(significand.to_uint64().to_double(), exponent)
          _ => 0.0
        }
      } else if "name".has_prefix(key) {
        name = Some(text)
      }
    }
    start = end + 1
  }
  { name, hint, flags, json, custom_wrap, }
}

///|
fn ColumnDefinitions::columns(
  self : ColumnDefinitions,
) -> Array[ColumnProperty] {
  match self {
    Names(names) => names.map(name => ColumnProperty::named(Some(name)))
    Properties(columns) => columns
  }
}

///|
// The pinned name lookup also accepts the shell-variable rendering of each header.
fn shell_name(name : String) -> String {
  let bytes = @utf8.encode(name)
  let result = StringBuilder()
  for i, byte in bytes {
    let letter = (byte >= b'A' && byte <= b'Z') ||
      (byte >= b'a' && byte <= b'z')
    if i == 0 && !letter {
      result.write_char('_')
    }
    result.write_char(
      if letter || (byte >= b'0' && byte <= b'9') {
        byte.to_int().to_char().unwrap()
      } else {
        '_'
      },
    )
  }
  if name.has_suffix("%") {
    result.write_string("PCT")
  }
  result.to_string()
}
