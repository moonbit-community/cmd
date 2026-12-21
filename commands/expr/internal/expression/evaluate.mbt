///|
pub suberror EvalError {
  EvalError(String)
}

///|
fn[T] fail(message : String) -> T raise EvalError {
  raise EvalError(message)
}

///|
priv struct Parser {
  args : Array[String]
  mut pos : Int32
}

///|
fn integer(s : String) -> Bool {
  let start = if s.has_prefix("-") { 1 } else { 0 }
  s.length() > start && s[start:].iter().all(c => c >= '0' && c <= '9')
}

///|
pub fn truth(s : String) -> Bool {
  // Only the empty string and signed or unsigned strings of zeros are false.
  if s == "" {
    return false
  }
  let start = if s.length() > 1 && s[0] == '-' { 1 } else { 0 }
  s[start:].iter().any(c => c != '0')
}

///|
fn precedence(s : String) -> Int32 {
  match s {
    "|" => 1
    "&" => 2
    "=" | "==" | "!=" | "<" | ">" | "<=" | ">=" => 3
    "+" | "-" => 4
    "*" | "/" | "%" => 5
    ":" => 6
    _ => 0
  }
}

///|
fn regex_match(value : String, pattern : String) -> String raise {
  let re = @bytere.compile(pattern)
  match re.find(value) {
    Some(hit) if hit.start == 0 =>
      if re.group_count() > 0 {
        hit.groups[1].unwrap_or("")
      } else {
        hit.end.to_string()
      }
    _ => if re.group_count() > 0 { "" } else { "0" }
  }
}

///|
fn Parser::atom(self : Parser, active : Bool) -> String raise {
  guard self.pos < self.args.length() else { fail("missing operand") }
  let token = self.args[self.pos]
  self.pos += 1
  match token {
    "(" => {
      let value = self.expression(1, active)
      guard self.pos < self.args.length() && self.args[self.pos] == ")" else {
        fail("missing closing parenthesis")
      }
      self.pos += 1
      value
    }
    "+" => {
      guard self.pos < self.args.length() else {
        fail("missing quoted operand")
      }
      let value = self.args[self.pos]
      self.pos += 1
      value
    }
    "length" => {
      let value = self.atom(active)
      if active {
        value.length().to_string()
      } else {
        ""
      }
    }
    "index" => {
      let value = self.atom(active)
      let chars = self.atom(active)
      if !active {
        return ""
      }
      let mut found = 0
      for i in 0..<value.length() {
        if chars.contains(value[i:i + 1]) {
          found = i + 1
          break
        }
      }
      found.to_string()
    }
    "substr" => {
      let value = self.atom(active)
      let offset = self.atom(active)
      let length = self.atom(active)
      if !active || !integer(offset) || !integer(length) {
        return ""
      }
      let start = @string.parse_bigint(offset)
      let count = @string.parse_bigint(length)
      if start <= BigInt::from_int(0) ||
        count <= BigInt::from_int(0) ||
        start > BigInt::from_int(value.length()) {
        return ""
      }
      let left = start.to_int() - 1
      let available = value.length() - left
      let take = if count > BigInt::from_int(available) {
        available
      } else {
        count.to_int()
      }
      value[left:left + take].to_owned()
    }
    "match" => {
      let value = self.atom(active)
      let pattern = self.atom(active)
      if active {
        regex_match(value, pattern)
      } else {
        ""
      }
    }
    ")" => fail("unexpected closing parenthesis")
    _ => token
  }
}

///|
fn binary(op : String, left : String, right : String) -> String raise {
  if op == ":" {
    return regex_match(left, right)
  }
  if op is ("=" | "==" | "!=" | "<" | ">" | "<=" | ">=") {
    let cmp = if integer(left) && integer(right) {
      @string.parse_bigint(left).compare(@string.parse_bigint(right))
    } else {
      left.compare(right)
    }
    let yes = match op {
      "=" | "==" => cmp == 0
      "!=" => cmp != 0
      "<" => cmp < 0
      ">" => cmp > 0
      "<=" => cmp <= 0
      _ => cmp >= 0
    }
    return if yes { "1" } else { "0" }
  }
  guard integer(left) && integer(right) else { fail("non-integer argument") }
  let a = @string.parse_bigint(left)
  let b = @string.parse_bigint(right)
  if (op == "/" || op == "%") && b.is_zero() {
    fail("division by zero")
  }
  let value = match op {
    "+" => a + b
    "-" => a - b
    "*" => a * b
    "/" => a / b
    _ => a % b
  }
  value.to_string()
}

///|
fn Parser::expression(
  self : Parser,
  minimum : Int32,
  active : Bool,
) -> String raise {
  let mut left = self.atom(active)
  while self.pos < self.args.length() {
    let op = self.args[self.pos]
    let level = precedence(op)
    if level < minimum {
      break
    }
    self.pos += 1
    // Skipped operands still consume their syntax, including parentheses.
    if !active || (op == "|" && truth(left)) {
      ignore(self.expression(level + 1, false))
    } else if op == "&" && !truth(left) {
      ignore(self.expression(level + 1, false))
      left = "0"
    } else {
      let right = self.expression(level + 1, true)
      left = match op {
        "|" => if truth(right) { right } else { "0" }
        "&" => if truth(right) { left } else { "0" }
        _ => binary(op, left, right)
      }
    }
  }
  left
}

///|
pub fn evaluate(args : Array[String]) -> String raise {
  let parser = { args, pos: 0, }
  let value = parser.expression(1, true)
  guard parser.pos == args.length() else {
    fail("unexpected argument: " + args[parser.pos])
  }
  value
}
