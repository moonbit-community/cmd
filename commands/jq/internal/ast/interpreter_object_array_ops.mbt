///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
fn has_key(container : Json, key : Json) -> Json raise InterpreterError {
  match (container, key) {
    (Null, _) => false
    (Object(fields), String(name)) => Json::boolean(fields.contains(name))
    (Array(values), Number(index, ..)) =>
      Json::boolean(index > -1.0 && index < values.length().to_double())
    _ =>
      raise TypeError(
        "Cannot check whether " +
        json_type_name(container) +
        " has a " +
        json_type_name(key) +
        " key",
      )
  }
}

///|
/// Evaluate to_entries
fn eval_to_entries(input : Json) -> Iter[Json] raise InterpreterError {
  match input {
    Object(obj) => {
      let entries = obj
        .iter()
        .map(fn(pair) { entry_from_pair(Json::string(pair.0), pair.1) })
        .collect()
      Iter::singleton(Json::array(entries))
    }
    Array(arr) =>
      Iter::singleton(
        Json::array(
          arr.mapi(fn(i, v) { entry_from_pair(Json::number(i.to_double()), v) }),
        ),
      )
    _ => raise TypeMismatch("object/array", json_type_name(input))
  }
}

///|
/// Evaluate from_entries
fn eval_from_entries(input : Json) -> Iter[Json] raise InterpreterError {
  match input {
    Array(arr) =>
      Iter::singleton(
        Json::object(Map::from_array(arr.filter_map(entry_to_pair))),
      )
    _ => raise TypeMismatch("array", json_type_name(input))
  }
}

///|
fn entry_from_pair(key : Json, value : Json) -> Json {
  let entry : Map[String, Json] = { "key": key, "value": value }
  Json::object(entry)
}

///|
fn entry_to_pair(entry : Json) -> (String, Json)? {
  guard entry is Object(obj) else { return None }
  guard obj.get("value") is Some(value) else { return None }
  match obj.get("key") {
    Some(String(key_str)) => Some((key_str, value))
    Some(Number(n, ..)) => Some((n.to_int().to_string(), value))
    _ =>
      match obj.get("name") {
        Some(String(key_str)) => Some((key_str, value))
        Some(Number(n, ..)) => Some((n.to_int().to_string(), value))
        _ => None
      }
  }
}
