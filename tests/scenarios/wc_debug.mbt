///|
async fn wc_debug_backend(
  fixture : @harness.Case,
  root : String,
  work : String,
  oracle_image? : String,
) -> Unit {
  @harness.prepare_fixture(work, fixture)
  let input = fixture.input()
  let expected = @harness.decode_hex(
    fixture.expected_stdout_hex.unwrap(),
    fixture.id,
  )
  let messages = fixture.expected_stderr_text.unwrap()
  let result = scenario_run(
    work,
    root,
    "wc",
    fixture.args,
    stdin=input,
    cwd=work,
    extra_env=fixture.environment,
  )
  assert_eq(result.status, fixture.expected_status)
  assert_eq(result.stdout, expected)
  assert_eq(result.stderr, @utf8.encode(messages))
  if oracle_image is Some(image) {
    let args = [
      "run",
      "--rm",
      "-i",
      "--user",
      @harness.docker_user(),
      "-v",
      work + ":/work:ro",
      "-w",
      "/work",
      "-e",
      "PATH=/oracle/bin",
    ]
    for name, value in fixture.environment {
      args.append(["-e", name + "=" + value])
    }
    args.append([image, "wc", ..fixture.args])
    let original = @harness.run_oracle_with_deadline(
      "docker",
      args,
      30000,
      evidence_dir=work + "/../oracle",
      stdin=input,
    )
    assert_false(original.timed_out)
    assert_eq(original.cleanup_error, None)
    assert_eq(original.output.status, result.status)
    assert_eq(original.output.stdout, expected)
    let lines = @utf8.decode(original.output.stderr).split("\n")
    let normalized = []
    let probed : Set[String] = Set([])
    for line in lines {
      let target = ["avx512", "avx2", "neon"]
        .iter()
        .find_first(name => {
          line == ("wc: " + name + " support not detected")[:] ||
          line == ("wc: using " + name + " hardware support")[:]
        })
      if target is Some(name) {
        assert_false(probed.contains(name))
        if probed.is_empty() {
          normalized.push("wc: using WebAssembly SIMD128 for line counting")
        }
        probed.insert(name)
      } else {
        normalized.push(line.to_owned())
      }
    }
    assert_eq(normalized.join("\n"), messages)
  }
}
