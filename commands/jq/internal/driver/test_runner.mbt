///|
async fn run_tests(path : String) -> Int32 {
  let text = if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
  let lines = text.split("\n").collect()
  let mut total = 0
  let mut passed = 0
  let mut malformed = 0
  let mut index = 0
  while index < lines.length() {
    let source = lines[index].trim().to_owned()
    index += 1
    if source == "" || source.has_prefix("#") {
      continue
    }
    total += 1
    @stdio.stdout.text.write(
      "Test #\{total}: '\{source}' at line number \{index}\n",
    )
    let start = index
    while index < lines.length() && !lines[index].trim().is_empty() {
      index += 1
    }
    let values = lines[start:index].map(line => @json.parse(line)) catch {
      _ => {
        malformed += 1
        continue
      }
    }
    guard values is [input, .. expected] else {
      malformed += 1
      continue
    }
    let actual = @engine.compile(source).apply(input) catch {
      error => {
        @stdio.stdout.text.write("*** \{error}\n")
        continue
      }
    }
    if expected.to_owned() == actual {
      passed += 1
    } else {
      @stdio.stdout.text.write(
        "*** Expected \{Json(expected.to_owned()).stringify()}, got \{Json(actual).stringify()}\n",
      )
    }
  }
  @stdio.stdout.text.write(
    "\{passed} of \{total} tests passed (\{malformed} malformed, 0 skipped)\n",
  )
  if total == passed {
    0
  } else {
    1
  }
}
