///|
priv struct PolicyRun {
  work : String
  wasm_root : String
}

///|
async fn PolicyRun::invoke(
  self : PolicyRun,
  policy : String,
  command : String,
  args : Array[String],
  stdin? : Bytes,
) -> @harness.RunResult {
  let profile = root_path(self.work, policy)
  let argv = @harness.command_args(
    self.wasm_root,
    command,
    args,
    policy=profile,
  )
  @harness.run(@harness.command_program(), argv, stdin?, cwd=self.work) catch {
    error => fail("\{command} with \{policy}: \{error}")
  }
}

///|
fn root_path(root : String, relative : String) -> String {
  @path.Path(root).join(Path(relative)).to_string()
}

///|
fn stdout_is(result : @harness.RunResult, expected : Bytes) -> Bool {
  result.status == 0 && @harness.bytes_equal(result.stdout, expected)
}
