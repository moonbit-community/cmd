///|
async fn acceleration_backend(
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
    fixture.command,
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
    args.append([image, fixture.command, ..fixture.args])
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
    let ieee = messages.contains("using slicing-by-8 CRC32B software support")
    let (targets, backend) = match fixture.command {
      "wc" =>
        (
          ["avx512", "avx2", "neon"],
          "wc: using WebAssembly SIMD128 for line counting",
        )
      _ if ieee =>
        (["pclmul"], "cksum: using slicing-by-8 CRC32B software support")
      _ =>
        (
          ["avx512", "avx2", "pclmul", "vmull"],
          "cksum: using software CRC lookup table",
        )
    }
    let lines = @utf8.decode(original.output.stderr).split("\n")
    let normalized = []
    let probed : Set[String] = Set([])
    for line in lines {
      let target = targets
        .iter()
        .find_first(name => {
          line == (fixture.command + ": " + name + " support not detected")[:] ||
          line == (fixture.command + ": using " + name + " hardware support")[:]
        })
      if target is Some(name) {
        if !ieee {
          assert_false(probed.contains(name))
        }
        if ieee || probed.is_empty() {
          normalized.push(backend)
        }
        probed.insert(name)
      } else {
        normalized.push(line.to_owned())
      }
    }
    assert_eq(normalized.join("\n"), messages)
  }
}
