///|
async fn check_chmod_policy(run : PolicyRun, failures : Array[String]) -> Unit {
  let fixture = root_path(run.work, "chmod-runner-fixture")
  @fs.write_file(fixture, b"policy-mode\n")
  if @platform.permission_mutation_supported() {
    @fs.chmod(fixture, 0o640)
  }
  let result = run.invoke("read-workspace.json", "chmod", ["600", fixture])
  record_result(
    result.status != 0,
    "chmod: read-only policy must deny mutation",
    failures,
  )
  record_result(
    @fs.read_file(fixture).text() == "policy-mode\n",
    "chmod: denial changed fixture contents",
    failures,
  )
  if @platform.permission_mutation_supported() {
    record_result(
      filesystem_mode(fixture).0 == 0o640,
      "chmod: denial changed fixture mode",
      failures,
    )
  } else {
    record_result(
      @harness.contains_bytes(result.stderr, "unsupported capability"),
      "chmod: Windows must return stable unsupported capability",
      failures,
    )
  }
}
