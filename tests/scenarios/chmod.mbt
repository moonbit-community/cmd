///|
async fn chmod_root_guard(
  fixture : @harness.Case,
  root : String,
  work : String,
  oracle_image? : String,
) -> Unit {
  let policy = work + "/read-only.json"
  @fs.write_file(policy, "{\"fs\":{\"read\":[\"*\"],\"write\":[]}}\n")
  @fs.write_file(work + "/sentinel", "retained")
  @fs.symlink(target="/", work + "/root-link")
  // Retained reports can be uploaded recursively, including after failures.
  defer @fs.remove(work + "/root-link", allow_missing=true)
  let program = @harness.command_program()
  let control = @harness.run_with_deadline(
    program,
    @harness.command_args(root, "chmod", ["600", "sentinel"], policy~),
    5000,
    cwd=work,
  )
  assert_false(control.timed_out)
  assert_eq(control.cleanup_error, None)
  assert_eq(control.output.status, 1)
  assert_true(
    @utf8.decode(control.output.stderr).contains(
      "changing permissions of 'sentinel'",
    ),
  )
  let result = @harness.run_with_deadline(
    program,
    @harness.command_args(root, "chmod", fixture.args, policy~),
    5000,
    cwd=work,
  )
  assert_false(result.timed_out)
  assert_eq(result.cleanup_error, None)
  assert_eq(result.output.status, fixture.expected_status)
  assert_eq(result.output.stdout, b"")
  assert_eq(
    result.output.stderr,
    @utf8.encode(fixture.expected_stderr_text.unwrap()),
  )
  if oracle_image is Some(image) {
    let original = @harness.run_oracle_with_deadline(
      "docker",
      [
        "run",
        "--rm",
        "--read-only",
        "--network",
        "none",
        "--cap-drop",
        "ALL",
        "--user",
        "65534:65534",
        "--tmpfs",
        "/work:rw,mode=1777",
        "-w",
        "/work",
        "-e",
        "PATH=/oracle/bin",
        "-e",
        "LC_ALL=C",
        image,
        "/bin/sh",
        "-c",
        "/bin/ln -s / root-link && exec /oracle/bin/chmod \"$@\"",
        "chmod",
        ..fixture.args,
      ],
      30000,
      evidence_dir=work + "/../oracle",
    )
    assert_false(original.timed_out)
    assert_eq(original.cleanup_error, None)
    assert_eq(original.output.status, result.output.status)
    assert_eq(original.output.stdout, result.output.stdout)
    assert_eq(original.output.stderr, result.output.stderr)
  }
}

///|
async fn chmod_link_traversal(
  fixture : @harness.Case,
  root : String,
  work : String,
  oracle_image? : String,
) -> Unit {
  async fn prepare_tree(directory : String) {
    @fs.mkdir(directory)
    @harness.prepare_fixture(directory, fixture)
    @fs.symlink(target="../outside", directory + "/tree/edge")
    @fs.symlink(target="../target", directory + "/tree/leaf")
  }
  async fn check_tree(directory : String, result : @harness.RunResult) {
    assert_eq(result.status, fixture.expected_status)
    assert_eq(result.stdout, b"")
    assert_eq(
      @utf8.decode(result.stderr),
      fixture.expected_stderr_text.unwrap(),
    )
    assert_eq(@harness.check_expected_files(fixture, directory), [])
    for path in ["tree/edge", "tree/leaf"] {
      assert_true(
        @fs.kind(directory + "/" + path, follow_symlink=false) is SymLink,
      )
    }
  }
  let candidate = work + "/candidate"
  prepare_tree(candidate)
  check_tree(
    candidate,
    scenario_run(work, root, "chmod", fixture.args, cwd=candidate),
  )
  if oracle_image is Some(image) {
    let reference = work + "/reference"
    prepare_tree(reference)
    let original = @harness.run_oracle_with_deadline(
      "docker",
      [
        "run",
        "--rm",
        "--network",
        "none",
        "--user",
        @harness.docker_user(),
        "-v",
        reference + ":/work",
        "-w",
        "/work",
        "-e",
        "PATH=/oracle/bin",
        "-e",
        "LC_ALL=C",
        image,
        "chmod",
        ..fixture.args,
      ],
      30000,
      evidence_dir=work + "/../oracle",
    )
    assert_false(original.timed_out)
    assert_eq(original.cleanup_error, None)
    check_tree(reference, original.output)
  }
}
