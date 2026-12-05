///|
/// Only the machine name and absolute fixture directory vary between runs.
/// The original's byte-for-byte expectations include the entire URL suffix,
/// link terminators, quotes, color sequences and layout.
fn ls_fixture_uri_prefix(host : String, work : String) -> String {
  let path = if @async.platform is Windows {
    work.replace_all(old="\\", new="/")
  } else {
    work
  }
  let absolute = if path.has_prefix("/") { path } else { "/" + path }
  let result = StringBuilder()
  for c in @utf8.encode(host + absolute) {
    match c {
      b'A'..<=b'Z'
      | b'a'..<=b'z'
      | b'0'..<=b'9'
      | b'.'
      | b'-'
      | b'_'
      | b'~'
      | b'/' => result.write_char(c.to_int().unsafe_to_char())
      _ => {
        result.write_char('%')
        let hex = c.to_int().to_string(radix=16)
        if hex.length() == 1 {
          result.write_char('0')
        }
        result.write_string(hex)
      }
    }
  }
  result.to_string()
}

///|
async fn ls_hyperlink_output(
  fixture : @harness.Case,
  work : String,
  root : String,
  oracle_image? : String,
) -> Unit {
  @harness.prepare_fixture(work, fixture)
  let template = fixture.expected_stdout_text.unwrap()
  let run = scenario_run(
    work,
    root,
    "ls",
    fixture.args,
    cwd=work,
    extra_env=fixture.environment,
  )
  let host = if @async.platform is Linux {
    @fs.read_file("/proc/sys/kernel/hostname").text().trim_end().to_owned()
  } else {
    ""
  }
  let expected = template.replace_all(
    old="{ROOT}",
    new=ls_fixture_uri_prefix(host, @fs.realpath(work)),
  )
  assert_eq(run.status, 0)
  assert_eq(run.stderr, b"")
  assert_eq(run.stdout, @utf8.encode(expected))
  if oracle_image is Some(image) {
    let args = [
      "run",
      "--rm",
      "-i",
      "--hostname",
      "ls-oracle",
      "--user",
      @harness.docker_user(),
      "-v",
      work + ":/work:ro",
      "-w",
      "/work",
    ]
    for name, value in fixture.environment {
      args.append(["-e", name + "=" + value])
    }
    args.append([image, "/oracle/bin/ls", ..fixture.args])
    let oracle = @harness.run_oracle_with_deadline(
      "docker",
      args,
      20000,
      evidence_dir=work + "/../oracle",
    )
    assert_false(oracle.timed_out)
    assert_eq(oracle.cleanup_error, None)
    assert_eq(oracle.output.status, 0)
    assert_eq(oracle.output.stderr, b"")
    assert_eq(
      oracle.output.stdout,
      @utf8.encode(template.replace_all(old="{ROOT}", new="ls-oracle/work")),
    )
  }
}
