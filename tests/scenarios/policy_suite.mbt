///|
async fn run_policy_suite(
  root : String,
  wasm_root : String,
  failures : Array[String],
) -> Unit {
  check_admission(root, failures)
  let temp = @fs.tmpdir(prefix="mooncmd-policy-")
  defer cleanup_compat_fixture(temp)
  let run = { work: @fs.realpath(temp), wasm_root, }
  let profiles = root_path(root, "tests/fixtures/policy")
  // Relative grants resolve against the profile's own directory. Keep them
  // beside the disposable workspace, never beside the source fixtures.
  for name in @fs.readdir(profiles) {
    if name.has_suffix(".json") {
      @fs.write_file(
        root_path(run.work, name),
        @fs.read_file(root_path(profiles, name)).binary(),
      )
    }
  }
  let inputs = root_path(run.work, "policy")
  @fs.mkdir(inputs)
  let input = root_path(inputs, "input.jsonl")
  let contents = @fs.read_file(root_path(profiles, "input.jsonl")).binary()
  @fs.write_file(input, contents)
  check_runtime_policy(run, failures)
  check_mutation_policy(run, failures)
  check_process_and_network_policy(run, failures)
  record_result(
    @fs.exists(input) && @fs.read_file(input).binary() == contents,
    "find: denied deletion changed the input",
    failures,
  )
  check_allowed_network_policy(run, failures)
  check_chmod_policy(run, failures)
}
