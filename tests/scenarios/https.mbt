///|
async fn run_https_cases(bin_root : String, failures : Array[String]) -> Unit {
  let output = @fs.tmpdir(prefix="mooncmd-https-")
  defer @dir.remove(output, recursive=true)
  @async.with_task_group <| group => {
    let (_, base) = @harness.spawn_https_fixture_process(
      group,
      output,
      fixture_directory=@harness.repository_path("tests/fixtures/http"),
    )
    let url = base + "/fixed.txt"
    let curl_verified = @harness.run_command(bin_root, "curl", ["-sf", url])
    let curl_insecure = @harness.run_command(bin_root, "curl", ["-skf", url])
    let wget_verified = @harness.run_command(bin_root, "wget", ["-qO-", url])
    let wget_insecure = @harness.run_command(bin_root, "wget", [
      "-qO-", "--no-check-certificate", url,
    ])
    record_result(
      curl_verified.status == 60 &&
      curl_insecure.status == 0 &&
      wget_verified.status == 5 &&
      wget_insecure.status == 0,
      "HTTPS certificate verification controls mismatch",
      failures,
    )
  }
}
