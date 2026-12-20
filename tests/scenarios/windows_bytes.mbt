///|
async fn windows_byte_observe(
  program : String,
  args : Array[String],
  source : String,
  work : String,
  receipts : String,
  input : Bytes,
) -> @harness.RunResult {
  if source == "redirect" {
    let status = @process.run(
        program,
        args,
        stdin=FromFile(work + "/payload"),
        stdout=ToFile(receipts + ".stdout"),
        stderr=ToFile(receipts + ".stderr"),
        cwd=work,
      ).exit_code
    @fs.write_text(receipts + ".status", status.to_string())
    return {
      status,
      stdout: @fs.read_binary(receipts + ".stdout"),
      stderr: @fs.read_binary(receipts + ".stderr"),
    }
  }
  let result = @harness.run(program, args, stdin=input, cwd=work)
  @fs.write_binary(receipts + ".stdout", result.stdout)
  @fs.write_binary(receipts + ".stderr", result.stderr)
  @fs.write_text(receipts + ".status", result.status.to_string())
  result
}
