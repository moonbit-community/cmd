///|
async fn run_stress_cases(bin_root : String, failures : Array[String]) -> Unit {
  let run = @harness.run_with_deadline(
    @harness.command_program(),
    @harness.command_args(bin_root, "seq", ["10000001"]),
    120000,
    stdin=b"",
  )
  // Digest of GNU coreutils 9.11 "seq 10000001", including every line ending.
  let digest = @harness.sha256_bytes(run.output.stdout)
  if run.timed_out ||
    run.cleanup_error is Some(_) ||
    run.output.status != 0 ||
    run.output.stderr != b"" ||
    digest != "40340aaa1c6e1dcd533073b338f5672ef4bf1b76efb32ccf9d595a0285d83809" {
    failures.push(
      "seq over-cap output: timeout=\{run.timed_out}, status=\{run.output.status}, sha256=\{digest}, cleanup=" +
      run.cleanup_error.unwrap_or("none"),
    )
  }
  for
    (option, input, expected) in [
      ("-c", Bytes::make(64 * 1024 * 1024 + 1, b'x'), b"67108865\n"),
      (
        "-l",
        Bytes::makei(2000001, i => if i % 2 == 0 { b'\x00' } else { b'\n' }),
        b"1000000\n",
      ),
    ] {
    let run = @harness.run_with_deadline(
      @harness.command_program(),
      @harness.command_args(bin_root, "wc", [option]),
      120000,
      stdin=input,
    )
    if run.timed_out ||
      run.cleanup_error is Some(_) ||
      run.output.status != 0 ||
      run.output.stderr != b"" ||
      run.output.stdout != expected {
      failures.push(
        "wc " +
        option +
        ": timeout=\{run.timed_out}, status=\{run.output.status}, stdout=\{run.output.stdout}, stderr=\{run.output.stderr}, cleanup=" +
        run.cleanup_error.unwrap_or("none"),
      )
    }
  }
}
