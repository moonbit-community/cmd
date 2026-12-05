///|
let named_digests : Array[(String, Digest)] = [
  ("bsd", Bsd),
  ("sysv", Sysv),
  ("crc", Crc),
  ("crc32b", Crc32b),
  ("md5", Fixed(Md5)),
  ("sha1", Fixed(Sha1)),
  ("sha224", Sha224),
  ("sha256", Fixed(Sha256)),
  ("sha384", Sha384),
  ("sha512", Fixed(Sha512)),
  ("sha2", Sha2),
  ("sha3", Sha3),
  ("blake2b", Blake2b),
  ("sm3", Sm3),
]

///|
fn parse_algorithm(value : String) -> Digest raise @args.CliError {
  if named_digests.iter().find_first(pair => pair.0 == value)
    is Some((_, digest)) {
    return digest
  }
  let choices = named_digests.map(pair => "  - " + @quoting.locale_word(pair.0))
  raise @args.CliError(
    kind=InvalidValue,
    option="algorithm",
    message="invalid argument " +
      @quoting.locale_word(value) +
      " for " +
      @quoting.locale_word("--algorithm") +
      "\nValid arguments are:\n" +
      choices.join("\n"),
  )
}

///|
fn parse_length(value : String) -> Int64 raise @args.CliError {
  let text = value.trim_start(chars=" \t\r\n\u000b\u000c")
  let negative = text.has_prefix("-")
  let digits = if negative || text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() && digits.iter().all(c => c >= '0' && c <= '9') else {
    raise @args.CliError(
      kind=InvalidValue,
      option="length",
      message="invalid length: " + @quoting.locale_word(value),
    )
  }
  // GNU clamps positive overflow before checking the chosen algorithm's range.
  let count = @string.parse_int64(digits) catch { _ => 9223372036854775807L }
  if negative && count > 0L {
    raise @args.CliError(
      kind=InvalidValue,
      option="length",
      message="invalid length: " +
        @quoting.locale_word(value) +
        ": Value too large for defined data type",
    )
  }
  count
}

///|
fn parse_cksum(
  args : ArrayView[String],
) -> (@args.ParsedArgs, Digest, Int64) raise @args.CliError {
  let occurrences : Map[String, Array[String?]] = Map([])
  let order = []
  let mut algorithm : Digest = Crc
  let mut length = 0L
  let operands = @args.scan_gnu_options(
    args,
    cksum_options(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      match name {
        "algorithm" => algorithm = parse_algorithm(value.unwrap())
        "length" => length = parse_length(value.unwrap())
        _ => ()
      }
      occurrences.get_or_init(name, () => []).push(value)
      order.push(name)
      name == "help" || name == "version"
    },
  )
  ({ occurrences, order, operands, }, algorithm, length)
}
