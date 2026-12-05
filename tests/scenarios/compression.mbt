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
  gzip_directory_order(root, work)
}

///|
async fn gzip_synchronous_append(root : String, work : String) -> Unit {
  let dest = work + "/synced-output"
  @fs.write_file(dest, b"prefix:")
  @fs.write_file(work + "/input.gz", @gzip.compress(b"payload\x00\xff"))
  let status = @process.run(
    @harness.command_program(),
    @harness.command_args(root, "gunzip", ["--synchronous", "-c", "input.gz"]),
    cwd=work,
    stdout=@process.redirect_to_file(
      dest,
      append=true,
      create_mode=OpenExisting,
    ),
    stderr=@process.redirect_to_file(work + "/sync.err"),
  )
  assert_eq(status, 0)
  assert_eq(@fs.read_file(work + "/sync.err").binary(), b"")
  assert_eq(@fs.read_file(dest).binary(), b"prefix:payload\x00\xff")
}

///|
/// Ignore the eight-byte gzip trailer, which identifies the edited input.
fn deflate_common_suffix(a : Bytes, b : Bytes) -> Int32 {
  let limit = a.length().min(b.length()) - 18
  for n = 0; n < limit; n = n + 1 {
    if a[a.length() - 9 - n] != b[b.length() - 9 - n] {
      break n
    }
  } nobreak {
    limit
  }
}

///|
async fn gzip_rsyncable_edits(
  root : String,
  work : String,
  oracle_image? : String,
) -> Unit {
  let mut seed = 0x6d2b79f5U
  let base = Bytes::makei(262144, _ => {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    if (seed & 1U) == 0U {
      b'\x00'
    } else {
      (seed >> 24).to_byte()
    }
  })
  let edited = base[:3007].to_owned() + b"unique edit" + base[3007:].to_owned()
  async fn check(run : async (String, Array[String], Bytes) -> Bytes) -> Bytes {
    let normal = run("normal", ["-cn6"], base)
    let normal_edit = run("normal-edit", ["-cn6"], edited)
    let flags = ["-cn6", "--rsyncable"]
    let encoded = run("rsyncable", flags, base)
    let encoded_edit = run("rsyncable-edit", flags, edited)
    assert_true(@gzip.decompress(encoded) == base)
    assert_true(@gzip.decompress(encoded_edit) == edited)
    let common = deflate_common_suffix(encoded, encoded_edit)
    assert_true(common >= 131072)
    assert_true(common > deflate_common_suffix(normal, normal_edit) + 100000)
    assert_true(encoded.length() <= normal.length() + normal.length() / 20)
    let zeros = Bytes::make(131072, b'\x00')
    let repeated = run("zeros", flags, zeros)
    assert_true(@gzip.decompress(repeated) == zeros)
    assert_true(repeated.length() < zeros.length() / 25)
    encoded_edit
  }
  let product = check((_label, args, input) => {
    let result = scenario_run(work, root, "gzip", args, stdin=input, cwd=work)
    assert_eq(result.status, 0)
    assert_eq(result.stderr, b"")
    result.stdout
  })
  let defaults = "--rsync -L -Sbad/ -9"
  let from_env = scenario_run(
    work,
    root,
    "gzip",
    ["-cn6"],
    stdin=edited,
    cwd=work,
    extra_env=Map([("GZIP", defaults)]),
  )
  assert_eq(from_env.status, 0)
  assert_eq(from_env.stderr, b"")
  assert_true(from_env.stdout == product)
  if oracle_image is Some(image) {
    async fn reference(
      label : String,
      args : Array[String],
      input : Bytes,
    ) -> Bytes {
      gnu_gzip(work, image, label, args, input)
    }
    let original = check(reference)
    assert_true(
      gnu_gzip(work, image, "environment", ["-cn6"], edited, defaults~) ==
      original,
    )
    let decoded = scenario_run(
      work,
      root,
      "gunzip",
      ["-c"],
      stdin=original,
      cwd=work,
    )
    assert_eq(decoded.status, 0)
    assert_eq(decoded.stderr, b"")
    assert_true(decoded.stdout == edited)
    assert_true(reference("decode-product", ["-dc"], product) == edited)
  }
}

///|
async fn gnu_gzip(
  work : String,
  image : String,
  label : String,
  args : Array[String],
  input : Bytes,
  defaults? : String,
) -> Bytes {
  let env = match defaults {
    Some(value) => ["-e", "GZIP=" + value]
    None => []
  }
  let result = @harness.run_oracle_with_deadline(
    "docker",
    ["run", "--rm", "-i", ..env, image, "/oracle/bin/gzip", ..args],
    30000,
    evidence_dir=work + "/gnu-" + label,
    stdin=input,
  )
  assert_false(result.timed_out)
  assert_eq(result.cleanup_error, None)
  assert_eq(result.output.status, 0)
  assert_eq(result.output.stderr, b"")
  result.output.stdout
}

///|
async fn gzip_rsyncable_short_member(
  fixture : @harness.Case,
  root : String,
  work : String,
  oracle_image? : String,
) -> Unit {
  let source = @harness.decode_hex(fixture.stdin_hex.unwrap(), fixture.id)
  let expected = @harness.decode_hex(
    fixture.expected_stdout_hex.unwrap(),
    fixture.id,
  )
  let run = scenario_run(
    work,
    root,
    "gzip",
    fixture.args,
    stdin=source,
    cwd=work,
  )
  assert_eq(run.status, 0)
  assert_eq(run.stderr, b"")
  assert_eq(run.stdout[:10], expected[:10])
  assert_eq(
    run.stdout[run.stdout.length() - 8:],
    expected[expected.length() - 8:],
  )
  assert_eq(@gzip.decompress(run.stdout), source)
  let normal = scenario_run(
    work,
    root,
    "gzip",
    fixture.args.filter(arg => arg != "--rsyncable"),
    stdin=source,
    cwd=work,
  )
  assert_eq(normal.status, 0)
  assert_eq(normal.stderr, b"")
  assert_eq(normal.stdout, run.stdout)
  if oracle_image is Some(image) {
    assert_eq(gnu_gzip(work, image, "member", fixture.args, source), expected)
    assert_eq(gnu_gzip(work, image, "decode", ["-dc"], run.stdout), source)
  }
}

///|
async fn gzip_directory_order(root : String, work : String) -> Unit {
  let dir = work + "/members"
  @fs.mkdir(dir)
  @fs.mkdir(dir + "/nested")
  for name in ["z.gz", ".hidden.gz", "nested/member.gz", "a.gz"] {
    @fs.write_file(dir + "/" + name, @gzip.compress(@utf8.encode(name)))
  }
  let expected = StringBuilder()
  let args = ["-cn"]
  for entry in @fs.readdir(dir) {
    let name = if entry == "nested" { "nested/member.gz" } else { entry }
    expected.write_string(name)
    args.push("members/" + name)
  }
  let decoded = scenario_run(work, root, "zcat", ["-r", "members"], cwd=work)
  assert_eq(decoded.status, 0)
  assert_eq(decoded.stderr, b"")
  assert_eq(decoded.stdout, @utf8.encode(expected.to_string()))
  let explicit = scenario_run(work, root, "gzip", args, cwd=work)
  let recursive = scenario_run(
    work,
    root,
    "gzip",
    ["-cnr", "members"],
    cwd=work,
  )
  assert_eq(explicit.status, 0)
  assert_eq(recursive.status, 0)
  assert_eq(recursive.stderr, b"")
  assert_eq(recursive.stdout, explicit.stdout)
}
