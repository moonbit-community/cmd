///|
async fn scenario_read_exact(
  reader : &@io.BinaryReader,
  trace : String,
  expected : String,
  assertion_id? : String,
) -> Unit {
  let expected = @utf8.encode(expected)
  let observed = reader.read_exactly(expected.length())
  @fs.write_binary(trace, observed, append=true)
  assert_eq(observed, expected)
  if assertion_id is Some(id) {
    @harness.assert_observation(
      id,
      "sh",
      Json(@harness.scenario_text(observed)),
      Json(@harness.scenario_text(expected)),
    )
  }
}

///|
async fn scenario_run(
  work : String,
  root : String,
  command : String,
  args : Array[String],
  stdin~ : Bytes = b"",
  cwd? : String,
  extra_env~ : Map[String, String] = Map([]),
) -> @harness.RunResult {
  let traces = @path.Path(work).dirname().join(Path("streams")).to_string()
  if !@fs.exists(traces) {
    @fs.mkdir(traces, recursive=true)
  }
  let prefix = traces + "/" + command + "-\{@fs.readdir(traces).length()}"
  let completed = @harness.run_with_deadline(
    @harness.command_program(),
    @harness.command_args(root, command, args),
    15000,
    stdin~,
    cwd?,
    extra_env~,
  )
  @fs.write_binary(prefix + ".stdout.bin", completed.output.stdout)
  @fs.write_binary(prefix + ".stderr.bin", completed.output.stderr)
  @fs.write_text(prefix + ".status.txt", completed.output.status.to_string())
  completed.require_completion()
  completed.output
}

///|
fn shell_quote(value : String) -> String {
  "'" + value.replace_all(old="'", new="'\\''") + "'"
}

///|
pub async fn run_test_helper(args : ArrayView[String]) -> Unit {
  match args {
    ["jobserver-bridge", work] => jobserver_bridge(work)
    ["environment", name] =>
      @stdio.stdout.text.write(@env.get_env_var(name).unwrap_or("") + "\n")
    ["wait-ready"] => {
      @stdio.stdout.text.write("ready\n")
      @async.sleep(60000)
    }
    ["capture-then-wait"] => {
      @stdio.stdout.text.write("partial stdout\n")
      @stdio.stderr.text.write("partial stderr\n")
      @async.sleep(60000)
    }
    ["alternating-streams"] => {
      for _ in 0..<64 {
        @stdio.stdout.text.write("out-one\n")
        @stdio.stderr.text.write("err-one\n")
        @stdio.stdout.text.write("out-two\n")
        @stdio.stderr.text.write("err-two\n")
      }
      @env.exit(7)
    }
    ["status-124"] => @env.exit(124)
    ["read-line"] =>
      for ;; {
        guard @stdio.stdin.peek() is Some(_) else { break }
        let byte = @stdio.stdin.read_exactly(1)
        @stdio.stdout.write(byte)
        if byte == b"\n" {
          break
        }
      }
    ["ready", root, name] => {
      @fs.write_text(root + "/" + name + ".ready", "ready")
      @async.with_timeout(10000, () => {
        while !@fs.exists(root + "/" + name + ".ack") {
          @async.sleep(5)
        }
      })
      @fs.write_text(root + "/" + name + ".done", "done")
    }
    _ => fail("unknown test helper")
  }
}
