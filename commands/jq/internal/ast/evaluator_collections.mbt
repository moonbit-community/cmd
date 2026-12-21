///|
fn order_stream(
  operation : Expr,
  key : Expr,
  input : Json,
  env : Env,
) -> Stream raise InterpreterError {
  guard input is Array(items) else {
    raise TypeMismatch("array", json_type_name(input))
  }
  // Evaluate each full key stream in input order. Requests can suspend here.
  Stream::values(items)
  .bind(value => evaluate(key, value, env).gather())
  .gather()
  .map(result => {
    guard result is Array(keys) else { abort("gather produces an array") }
    if items.is_empty() {
      return if operation is (MinBy(_) | MaxBy(_)) { null } else { [] }
    }
    if operation is (MinBy(_) | MaxBy(_)) {
      let minimum = operation is MinBy(_)
      let mut best = 0
      for i in 1..<items.length() {
        let order = compare_json(keys[i], keys[best])
        // jq keeps the first minimum and the last maximum.
        if (minimum && order < 0) || (!minimum && order >= 0) {
          best = i
        }
      }
      return items[best]
    }
    let grouping = operation is GroupBy(_)
    let order = FixedArray::makei(items.length(), i => i)
    order.stable_sort_by((a, b) => compare_value(keys[a], keys[b], grouping))
    if operation is SortBy(_) {
      return Json::array(order.iter().map(i => items[i]).collect())
    }
    let values = []
    let mut start = 0
    while start < order.length() {
      let first = order[start]
      let mut end = start + 1
      while end < order.length() &&
            compare_value(keys[first], keys[order[end]], grouping) == 0 {
        end += 1
      }
      if grouping {
        values.push(
          Json::array(Array::makei(end - start, i => items[order[start + i]])),
        )
      } else {
        values.push(items[first])
      }
      start = end
    }
    Json::array(values)
  })
}

///|
fn walk_stream(filter : Expr, input : Json, env : Env) -> Stream {
  match input {
    Array(items) =>
      Stream::values(items)
      .bind(value => walk_stream(filter, value, env))
      .gather()
      .bind(value => evaluate(filter, value, env))
    Object(fields) => {
      let pairs = fields.to_array()
      fn visit(index : Int32, result : Map[String, Json]) -> Stream {
        if index == pairs.length() {
          return evaluate(filter, Json::object(result), env)
        }
        let (key, value) = pairs[index]
        walk_stream(filter, value, env).bind(value => {
          let next = result.copy()
          next[key] = value
          visit(index + 1, next)
        })
      }
      visit(0, Map([]))
    }
    _ => evaluate(filter, input, env)
  }
}
