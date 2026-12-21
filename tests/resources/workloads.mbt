///|
#derive(Eq)
priv enum InputLayout {
  Records
  MixedText
  MixedBytes
  LongRecord
  DiffRecords
  Sections
}

///|
fn input_layout(
  command : String,
  regime : String,
  long : Bool,
  mixed : Bool,
) -> InputLayout {
  if regime == "single-record-control" {
    return LongRecord
  }
  match command {
    "diff" => DiffRecords
    "csplit" => Sections
    _ if long => LongRecord
    _ if !mixed => Records
    "rev" => MixedText
    _ => MixedBytes
  }
}

///|
fn arguments(
  command : String,
  input : String,
  changed : String,
  binary : Bool,
) -> Array[String] {
  match command {
    "split" => ["-b", "8M", "-", "part-"]
    "csplit" => ["-s", "-n", "6", "-f", "part-", "-", "/^SECTION /", "{*}"]
    "sort" => ["-S", "4M"]
    "column" => ["-t"]
    "grep" => if binary { ["-a", "-F", "needle"] } else { ["-F", "needle"] }
    "cut" => ["-b", "1-8"]
    "wc" => ["-l"]
    "gzip" => ["-n", "-c"]
    "diff" => ["--label", "left", "--label", "right", "-u", input, changed]
    "strings" => ["-a"]
    _ => []
  }
}

///|
async fn decode(program : String, input : String, output : String) -> Bool {
  let result = @async.with_timeout(900000, () => {
    @process.run(
      program,
      ["-d", "-c"],
      stdin=FromFile(input),
      stdout=ToFile(output),
    ).exit_code
  })
  result == 0
}
