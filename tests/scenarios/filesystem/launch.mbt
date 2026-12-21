///|
priv struct Launch {
  program : String
  prefix : Array[String]
  source_version : String
  published : Bool
}

///|
async fn retain_launch(
  launch : Launch,
  args : Array[String],
  trace : String,
) -> Unit {
  if launch.published {
    @fs.write_text(
      trace + ".invocation.json",
      @harness.canonical_json({
        "backend": "published-wasm",
        "source_version": launch.source_version,
        "program": launch.program,
        "args": launch.prefix + args,
      }),
    )
  }
}

///|
async fn run_mv(
  launch : Launch,
  work : String,
  args : Array[String],
  directory : String,
) -> @harness.RunResult {
  let traces = @path.Path(work).dirname().join(Path("streams")).to_string()
  @fs.mkdir(traces, recursive=true, allow_existing=true)
  let prefix = traces + "/mv-\{@fs.readdir(traces).length()}"
  retain_launch(launch, args, prefix)
  let completed = @harness.run_with_deadline(
    launch.program,
    launch.prefix + args,
    15000,
    stdin=b"",
    cwd=directory,
  )
  @fs.write_binary(prefix + ".stdout.bin", completed.output.stdout)
  @fs.write_binary(prefix + ".stderr.bin", completed.output.stderr)
  @fs.write_text(prefix + ".status.txt", completed.output.status.to_string())
  completed.require_completion()
  completed.output
}
