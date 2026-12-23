///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Rank of a JSON value's type in jq's ordering:
/// null < false < true < numbers < strings < arrays < objects.
fn json_type_rank(v : Json) -> Int32 {
  match v {
    Null => 0
    False => 1
    True => 2
    Number(_) => 3
    String(_) => 4
    Array(_) => 5
    Object(_) => 6
  }
}

///|
/// Compare JSON values using jq's total order (used by comparisons, `==`,
/// sorting, `unique`, `min`/`max`, ...).
fn compare_json(a : Json, b : Json) -> Int32 {
  let rank_a = json_type_rank(a)
  let rank_b = json_type_rank(b)
  if rank_a != rank_b {
    return rank_a.compare(rank_b)
  }
  match (a, b) {
    (Number(x, repr=left), Number(y, repr=right)) => {
      let order = x.compare(y)
      // Binary64 rounding is monotone. Only ties between distinct decimal
      // literals need an exact comparison. Computed numbers have no spelling.
      guard order == 0 && left is Some(l) && right is Some(r) && l != r else {
        return order
      }
      let lhs = @decimal.Decimal::parse(l) catch { _ => return order }
      let rhs = @decimal.Decimal::parse(r) catch { _ => return order }
      Compare::compare(lhs, rhs)
    }
    (String(x), String(y)) => compare_code_points(x, y)
    (Array(x), Array(y)) => {
      for i in 0..<x.length().min(y.length()) {
        let order = compare_json(x[i], y[i])
        if order != 0 {
          return order
        }
      }
      x.length().compare(y.length())
    }
    (Object(x), Object(y)) => compare_objects(x, y)
    // Same rank and not a container, number or string: null/false/true.
    _ => 0
  }
}

///|
/// Compare strings lexicographically by Unicode code point, as jq does.
/// (MoonBit's `String::compare` orders by length first.)
fn compare_code_points(a : String, b : String) -> Int32 {
  let iter_a = a.iter()
  let iter_b = b.iter()
  while true {
    match (iter_a.next(), iter_b.next()) {
      (None, None) => return 0
      (None, Some(_)) => return -1
      (Some(_), None) => return 1
      (Some(x), Some(y)) => if x != y { return x.compare(y) }
    }
  }
  0
}

///|
fn sorted_object_keys(obj : Map[String, Json]) -> Array[String] {
  let keys = obj.keys().collect()
  keys.sort_by(compare_code_points)
  keys
}

///|
/// Objects compare first by their sorted key arrays, then value by value in
/// sorted key order.
fn compare_objects(x : Map[String, Json], y : Map[String, Json]) -> Int32 {
  let keys_x = sorted_object_keys(x)
  let keys_y = sorted_object_keys(y)
  for i in 0..<keys_x.length().min(keys_y.length()) {
    let cmp = compare_code_points(keys_x[i], keys_y[i])
    if cmp != 0 {
      return cmp
    }
  }
  let cmp = keys_x.length().compare(keys_y.length())
  if cmp != 0 {
    return cmp
  }
  for key in keys_x {
    let cmp = compare_json(x[key], y[key])
    if cmp != 0 {
      return cmp
    }
  }
  0
}
