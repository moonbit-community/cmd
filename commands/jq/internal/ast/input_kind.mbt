///|
#derive(Eq, ToJson, Debug)
pub(all) enum InputKind {
  Arrays
  Objects
  Iterables
  Booleans
  Numbers
  Normals
  Finites
  Strings
  Nulls
  Scalars
}

///|
fn InputKind::accepts(self : InputKind, input : Json) -> Bool {
  match self {
    Arrays => input is Array(_)
    Objects => input is Object(_)
    Iterables => input is (Array(_) | Object(_))
    Booleans => input is (True | False)
    Numbers => input is Number(_)
    Normals =>
      input is Number(n, ..) && n.is_finite() && n.abs() >= @double.min_positive
    Finites => input is Number(n, ..) && !n.is_inf()
    Strings => input is String(_)
    Nulls => input is Null
    Scalars => !(input is (Array(_) | Object(_)))
  }
}

///|
#derive(Eq, ToJson, Debug)
pub(all) enum Conversion {
  IsFinite
  IsInfinite
  IsNormal
  IsNan
  ToNumber
  ToBoolean
  Utf8Length
  Trim
  TrimLeft
  TrimRight
}

///|
fn describe_value(input : Json) -> String {
  let text = input.stringify()
  let bytes = @encoding/utf8.encode(text)
  if bytes.length() <= 29 {
    return json_type_name(input) + " (" + text + ")"
  }
  let closing = match input {
    String(_) => "\""
    Array(_) => "]"
    Object(_) => "}"
    _ => ""
  }
  // jq fits the UTF-8 prefix, ellipsis and closing delimiter in 29 bytes.
  let mut end = 26 - closing.length()
  while (bytes[end].to_int() & 0xC0) == 0x80 {
    end -= 1
  }
  let prefix = @encoding/utf8.decode_lossy(bytes[:end])
  json_type_name(input) + " (" + prefix + "..." + closing + ")"
}

///|
fn Conversion::apply(
  self : Conversion,
  input : Json,
) -> Json raise InterpreterError {
  match self {
    IsFinite => Json::boolean(InputKind::Finites.accepts(input))
    IsNormal => Json::boolean(InputKind::Normals.accepts(input))
    IsNan => Json::boolean(input is Number(n, ..) && n.is_nan())
    IsInfinite => Json::boolean(input is Number(n, ..) && n.is_inf())
    ToBoolean =>
      match input {
        True | False => input
        String("true") => true
        String("false") => false
        _ =>
          raise TypeError(
            describe_value(input) + " cannot be parsed as a boolean",
          )
      }
    ToNumber =>
      match input {
        Number(_) => input
        String(text) =>
          match text.to_lower() {
            "nan" | "+nan" | "-nan" => Json::number(@double.not_a_number)
            "inf" | "+inf" | "infinity" | "+infinity" =>
              Json::number(@double.infinity)
            "-inf" | "-infinity" => Json::number(@double.neg_infinity)
            _ =>
              match parse_number(text) {
                Some(value) => value
                None =>
                  raise TypeError(
                    describe_value(input) + " cannot be parsed as a number",
                  )
              }
          }
        _ =>
          raise TypeError(
            describe_value(input) + " cannot be parsed as a number",
          )
      }
    Utf8Length =>
      match input {
        String(value) =>
          Json::number(@encoding/utf8.encode(value).length().to_double())
        _ =>
          raise TypeError(
            describe_value(input) + " only strings have UTF-8 byte length",
          )
      }
    Trim | TrimLeft | TrimRight => {
      guard input is String(value) else {
        raise TypeError("trim input must be a string")
      }
      let blanks = "\t\n\u000b\u000c\r \u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000"
      let result = match self {
        TrimLeft => value.trim_start(chars=blanks)
        TrimRight => value.trim_end(chars=blanks)
        _ => value.trim(chars=blanks)
      }
      Json::string(result.to_owned())
    }
  }
}
