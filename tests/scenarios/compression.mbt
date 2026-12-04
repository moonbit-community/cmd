///|
async fn compression_selectors_scenario(root : String, work : String) -> Unit {
  let original = @utf8.encode(
      "abracadabra 0123456789 abracadabra\n".repeat(512),
    ) +
    b"\x00\xfftail"
  @fs.write_file(work + "/payload", original)
  for level in 1..<=9 {
    let spelling = if level == 1 {
      "--fast"
    } else if level == 9 {
      "--best"
    } else {
      "-" + level.to_string()
    }
    let overridden = if level == 1 { "--best" } else { "--fast" }
    let encoded = scenario_run(
      work,
      root,
      "gzip",
      ["-cn", spelling, "payload"],
      cwd=work,
    )
    assert_eq(encoded.status, 0)
    assert_eq(encoded.stderr, b"")
    assert_true(encoded.stdout.length() < original.length())
    let decoded = @gzip.decompress(encoded.stdout)
    assert_eq(decoded, original)
    assert_eq(
      encoded.stdout[:8].to_owned(),
      b"\x1f\x8b\x08\x00\x00\x00\x00\x00",
    )
    let extra = if level == 1 { 4 } else if level == 9 { 2 } else { 0 }
    assert_eq(encoded.stdout[8].to_int(), extra)
    let repeated = scenario_run(
      work,
      root,
      "gzip",
      ["-cn", overridden, spelling, "payload"],
      cwd=work,
    )
    assert_eq(repeated.status, 0)
    assert_eq(repeated.stderr, b"")
    assert_eq(repeated.stdout, encoded.stdout)
    let retained = @fs.read_file(work + "/payload").binary()
    assert_eq(retained, original)

    @harness.assert_observation(
      "gzip/level-" + level.to_string(),
      "gzip",
      {
        "status": encoded.status,
        "stderr": @harness.scenario_text(encoded.stderr),
        "decoded": decoded == original,
        "metadata_omitted": encoded.stdout[:8].to_owned() ==
        b"\x1f\x8b\x08\x00\x00\x00\x00\x00",
        "extra_flags": encoded.stdout[8].to_int(),
        "compressed": encoded.stdout.length() < original.length(),
        "last_value": repeated.stdout == encoded.stdout,
        "retained": retained == original,
      },
      {
        "status": 0,
        "stderr": "",
        "decoded": true,
        "metadata_omitted": true,
        "extra_flags": extra,
        "compressed": true,
        "last_value": true,
        "retained": true,
      },
    )
  }
  let named = scenario_run(work, root, "gzip", ["-c", "payload"], cwd=work)
  assert_eq(named.status, 0)
  assert_eq(named.stderr, b"")
  guard named.stdout is [0x1f, 0x8b, 8, 8, u32le(mtime), _, os_code, ..] else {
    fail("expected a named gzip member")
  }
  let (seconds, _) = filesystem_native_unix_time(@fs.mtime(work + "/payload"))
  assert_eq(mtime, seconds.to_uint())
  assert_eq(os_code, if @async.platform is Windows { b'\x0b' } else { b'\x03' })
  assert_eq(named.stdout[10:18].to_owned(), b"payload\x00")
  assert_eq(@gzip.decompress(named.stdout), original)
  assert_eq(@fs.read_file(work + "/payload").binary(), original)
  let status = @process.run(
    @harness.command_program(),
    @harness.command_args(root, "gzip", ["-cN"]),
    cwd=work,
    stdin=@process.redirect_from_file(work + "/payload"),
    stdout=@process.redirect_to_file(work + "/from-stdin.gz"),
    stderr=@process.redirect_to_file(work + "/from-stdin.err"),
  )
  let redirected = @fs.read_file(work + "/from-stdin.gz").binary()
  let errors = @fs.read_file(work + "/from-stdin.err").text()
  if @async.platform is Windows {
    assert_eq(status, 2)
    assert_eq(redirected, b"")
    assert_eq(
      errors, "gzip: cannot inspect the modification time of standard input on Windows; use -n\n",
    )
  } else {
    assert_eq(status, 0)
    assert_eq(errors, "")
    assert_eq(redirected[3], b'\x00')
    assert_eq(redirected[4:8].to_owned(), named.stdout[4:8].to_owned())
    assert_eq(@gzip.decompress(redirected), original)
  }
}
