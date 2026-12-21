///|
const MAX_NUMBER_CHARACTERS = 4096

///|
const MAX_DECIMAL_EXPONENT = 4096

///|
const MAX_DECIMAL_SCALE = 4096

///|
priv suberror SeqError {
  SeqError(String)
}

///|
priv struct Decimal {
  coefficient : BigInt
  scale : Int32
  integer_width : Int32
  negative_zero : Bool
}

///|
fn pow10(exponent : Int32) -> BigInt {
  BigInt::from_int(10).pow(BigInt::from_int(exponent))
}

///|
fn parse_decimal(text : String) -> Decimal raise SeqError {
  if text == "" || text.contains("_") || text.length() > MAX_NUMBER_CHARACTERS {
    raise SeqError("invalid number: '\{text}'")
  }
  let mut start = 0
  let mut negative = false
  if text[0] == '+' || text[0] == '-' {
    negative = text[0] == '-'
    start = 1
  }
  if start == text.length() {
    raise SeqError("invalid number: '\{text}'")
  }
  let mut exponent_index = -1
  for index in start..<text.length() {
    if text[index] == 'e' || text[index] == 'E' {
      if exponent_index >= 0 {
        raise SeqError("invalid number: '\{text}'")
      }
      exponent_index = index
    }
  }
  let mantissa_end = if exponent_index < 0 {
    text.length()
  } else {
    exponent_index
  }
  let exponent = if exponent_index < 0 {
    0
  } else {
    let exponent_text = text[exponent_index + 1:]
    @string.parse_int(exponent_text) catch {
      _ => raise SeqError("invalid exponent: '\{text}'")
    }
  }
  if exponent > MAX_DECIMAL_EXPONENT || exponent < -MAX_DECIMAL_EXPONENT {
    raise SeqError("exponent out of supported range: '\{text}'")
  }
  let digits = StringBuilder()
  let mut decimal_seen = false
  let mut fractional_digits = 0
  for digit in text[start:mantissa_end] {
    match digit {
      '0'..<='9' => {
        digits.write_char(digit)
        if decimal_seen {
          fractional_digits += 1
        }
      }
      '.' if !decimal_seen => decimal_seen = true
      _ => raise SeqError("invalid number: '\{text}'")
    }
  }
  if digits.is_empty() {
    raise SeqError("invalid number: '\{text}'")
  }
  let digits = digits.to_string()
  let mut coefficient = @string.parse_bigint(digits) catch {
    _ => raise SeqError("number out of range: '\{text}'")
  }
  if negative {
    coefficient = -coefficient
  }
  let scale = fractional_digits - exponent
  if scale > MAX_DECIMAL_SCALE || scale < -MAX_DECIMAL_SCALE {
    raise SeqError("number precision exceeds the supported limit: '\{text}'")
  }
  let integer_width = (digits.length() - fractional_digits).max(1) +
    exponent.max(0) +
    (if negative { 1 } else { 0 })
  if scale < 0 {
    coefficient = coefficient * pow10(-scale)
  }
  {
    coefficient,
    scale: scale.max(0),
    integer_width,
    negative_zero: negative && coefficient.is_zero(),
  }
}

///|
fn Decimal::at_scale(self : Decimal, scale : Int32) -> BigInt {
  if scale == self.scale {
    self.coefficient
  } else {
    self.coefficient * pow10(scale - self.scale)
  }
}

///|
fn render_decimal(
  coefficient : BigInt,
  scale : Int32,
  negative_zero~ : Bool = false,
) -> String {
  let negative = coefficient.compare_int(0) < 0 || negative_zero
  let absolute = if negative { -coefficient } else { coefficient }
  let digits = absolute.to_string()
  let body = if scale == 0 {
    digits
  } else if digits.length() <= scale {
    "0." + "0".repeat(scale - digits.length()) + digits
  } else {
    let split = digits.length() - scale
    digits[:split].to_owned() + "." + digits[split:].to_owned()
  }
  if negative {
    "-" + body
  } else {
    body
  }
}

///|
fn zero_pad(text : String, width : Int32) -> String {
  if text.length() >= width {
    return text
  }
  let zeros = "0".repeat(width - text.length())
  if text.has_prefix("-") {
    "-" + zeros + text[1:].to_owned()
  } else {
    zeros + text
  }
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  let mut separator = "\n"
  let mut equal_width = false
  let mut format : String? = None
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg == "--" {
      i += 1
      break
    } else if metadata_option_matches("equal-width", arg) {
      equal_width = true
    } else if metadata_option_matches("format", arg) {
      if i + 1 >= args.length() {
        raise SeqError(
          "option '\{arg}' requires an argument\nTry 'seq --help' for more information.",
        )
      }
      i += 1
      format = Some(args[i])
    } else if arg.has_prefix("--format=") {
      format = Some(arg[9:].to_owned())
    } else if arg.has_prefix("-f") && arg.length() > 2 {
      format = Some(arg[2:].to_owned())
    } else if metadata_option_matches("separator", arg) {
      if i + 1 >= args.length() {
        raise SeqError("missing separator")
      }
      i += 1
      separator = args[i]
    } else if arg.has_prefix("-s") && arg.length() > 2 {
      separator = arg[2:].to_owned()
    } else if arg.has_prefix("--separator=") {
      separator = arg[12:].to_owned()
    } else if metadata_option_matches("help", arg) {
      @stdio.stdout.text.write(metadata_help())
      return
    } else if metadata_option_matches("version", arg) {
      @stdio.stdout.text.write("seq \{MODULE_VERSION}\n")
      return
    } else if arg.has_prefix("-") &&
      arg.length() > 1 &&
      !(arg[1] is ('0'..<='9' | '.')) {
      raise SeqError(@args.with_help_hint("seq", "invalid option: '\{arg}'"))
    } else {
      break
    }
    i += 1
  }
  let (start, increment, end) = match args[i:] {
    [last] => ("1", "1", last)
    [first, last] => (first, "1", last)
    [first, step, last] => (first, step, last)
    _ => raise SeqError("expected one to three operands")
  }
  if format is Some(text) {
    let descriptor = parse_float_format(text)
    if equal_width {
      raise SeqError(
        "format string may not be specified when printing equal width strings\nTry 'seq --help' for more information.",
      )
    }
    print_formatted(start, increment, end, descriptor, separator)
    return
  }
  let first = parse_decimal(start)
  let step = parse_decimal(increment)
  let last = parse_decimal(end)
  let step_direction = step.coefficient.compare_int(0)
  if step_direction == 0 {
    raise SeqError("zero increment")
  }
  let precision = first.scale.max(step.scale)
  let width = if equal_width {
    first.integer_width.max(last.integer_width) +
    (if precision > 0 { precision + 1 } else { 0 })
  } else {
    0
  }
  let separator_bytes = @utf8.encode(separator)
  match
    (first.bounded_integer(), step.bounded_integer(), last.bounded_integer()) {
    (Some(first), Some(step), Some(last)) if width <= INTEGER_WIDTH &&
      separator_bytes.length() <= BUFFER_SIZE - INTEGER_WIDTH - 1 => {
      print_integers(
        IntegerSequence::new(first, step, last, separator_bytes, width),
        @stdio.stdout,
      )
      return
    }
    _ => ()
  }
  // LAST can be more precise than the output. Compare at its full scale.
  let comparison_scale = precision.max(last.scale)
  let factor = pow10(comparison_scale - precision)
  let limit = last.at_scale(comparison_scale)
  let increment = step.at_scale(precision)
  let mut current = first.at_scale(precision)
  let mut emitted = false
  let buffer = @io.BufferedWriter(@stdio.stdout, size=BUFFER_SIZE)
  let output = @io.Utf8Writer(buffer)
  while (current * factor).compare(limit) * step_direction <= 0 {
    if emitted {
      output.write(separator)
    }
    let rendered = render_decimal(
      current,
      precision,
      negative_zero=!emitted && first.negative_zero,
    )
    output.write(zero_pad(rendered, width))
    emitted = true
    current += increment
  }
  if emitted {
    output.write("\n")
  }
  buffer.flush()
}

///|
pub async fn run_main() -> Unit {
  run(@env.args()[1:]) catch {
    SeqError(message) => {
      @stdio.stderr.text.write("seq: \{message}\n")
      @env.exit(1)
    }
    error => {
      @stdio.stderr.text.write("seq: \{error}\n")
      @env.exit(1)
    }
  }
}
