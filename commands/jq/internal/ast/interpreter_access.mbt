///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
fn normalize_index(idx : Int32, len : Int32) -> Int32 {
  if idx < 0 {
    len + idx
  } else {
    idx
  }
}

///|
fn clamp_index(value : Int32, len : Int32) -> Int32 {
  if value < 0 {
    0
  } else if value > len {
    len
  } else {
    value
  }
}

///|
fn index_in_bounds(idx : Int32, len : Int32) -> Bool {
  idx >= 0 && idx < len
}

///|
fn array_index_or_null(arr : Array[Json], len : Int32, idx : Int32) -> Json {
  let actual_idx = normalize_index(idx, len)
  if index_in_bounds(actual_idx, len) {
    arr[actual_idx]
  } else {
    null
  }
}

///|
/// Evaluate field access against input JSON
fn eval_key_access(key : String, input : Json) -> Iter[Json] {
  match input {
    Object(obj) => Iter::singleton(obj.get(key).unwrap_or(null))
    _ => Iter::singleton(null)
  }
}

///|
/// Evaluate array indexing and iteration
fn eval_index_access(indices : Array[Int32], input : Json) -> Iter[Json] {
  match indices {
    [] =>
      // Empty index means iterate over array/object values
      match input {
        Array(arr) => arr.iter()
        Object(obj) => obj.values()
        _ => Iter::empty()
      }
    _ =>
      // Multiple indices produce multiple results
      match input {
        Array(arr) => {
          let len = arr.length()
          indices.iter().map(fn(idx) { array_index_or_null(arr, len, idx) })
        }
        _ => Iter::repeat(null).take(indices.length())
      }
  }
}

///|
fn eval_slice_access(
  start : Int32?,
  end : Int32?,
  input : Json,
) -> Iter[Json] raise InterpreterError {
  match input {
    Null => Iter::singleton(null)
    Array(items) => {
      let len = items.length()
      let lo = clamp_index(normalize_index(start.unwrap_or(0), len), len)
      let hi = clamp_index(normalize_index(end.unwrap_or(len), len), len)
      Iter::singleton(Json::array(items[lo:hi.max(lo)].to_owned()))
    }
    String(text) => {
      fn offset(index : Int32) -> Int32 {
        text
        .offset_of_nth_char(index)
        .unwrap_or(if index < 0 { 0 } else { text.length() })
      }
      let lo = start.map(offset).unwrap_or(0)
      let hi = end.map(offset).unwrap_or(text.length())
      Iter::singleton(Json::string(text[lo:hi.max(lo)].to_owned()))
    }
    _ => raise TypeMismatch("string", json_type_name(input))
  }
}
