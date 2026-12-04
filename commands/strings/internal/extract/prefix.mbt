///|
fn digit(value : Int32) -> Char {
  if value < 10 {
    ('0'.to_int() + value).to_char().unwrap()
  } else {
    ('a'.to_int() + value - 10).to_char().unwrap()
  }
}

///|
fn radix_string(value : Int64, radix : Int32) -> String {
  if value == 0 {
    return "0"
  }
  let mut number = value
  let mut result = ""
  while number > 0 {
    result = digit((number % radix.to_int64()).to_int()).to_string() + result
    number /= radix.to_int64()
  }
  result
}

///|
fn record_prefix(
  path : String,
  offset : Int64,
  prefix : Bool,
  radix : Int32?,
) -> String {
  let mut line = ""
  if prefix {
    line += (if path == "-" { "{standard input}" } else { path }) + ": "
  }
  match radix {
    Some(base) => {
      let address = radix_string(offset, base)
      line += " ".repeat((7 - address.length()).max(0)) + address + " "
    }
    None => ()
  }
  line
}
