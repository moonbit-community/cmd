///|
async fn shell_interactive_scenario(root : String, work : String) -> Unit {
  let startup = work + "/startup.sh"
  @fs.write_text(startup, "STARTUP=loaded\n")
  let program = @harness.command_program()
  let args = @harness.command_args(root, "sh", ["-i"])
  @async.with_task_group(group => {
    let (stdin, writer) = @process.write_to_process()
    let (stdout, output) = @process.read_from_process()
    let (stderr, error) = @process.read_from_process()
    let child = @harness.spawn(
      group,
      program,
      args,
      stdin~,
      stdout=output,
      stderr=error,
      cwd=work,
      extra_env={ "PS1": "P> ", "PS2": "C> ", "ENV": startup },
      cancel_handler=@process.hard_cancel(),
    )
    group.add_defer(() => {
      writer.close()
      stdout.close()
      stderr.close()
      child.cancel()
      @async.protect_from_cancel(() => ignore(child.wait()))
    })
    scenario_read_exact(
      stderr,
      work + "/../stderr.bin",
      "P> ",
      assertion_id="sh/prompt",
    )
    writer.text.write("VALUE=kept\n")
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("printf '%s|%s\\n' \"$VALUE\" \"$STARTUP\"\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "kept|loaded\n",
      assertion_id="sh/startup-state",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    for
      (line, prompt) in [
        ("if true; then\n", "C> "),
        ("printf 'multiline\\n'\n", "C> "),
      ] {
      writer.text.write(line)
      scenario_read_exact(stderr, work + "/../stderr.bin", prompt)
    }
    writer.text.write("fi\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "multiline\n",
      assertion_id="sh/multiline",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("read ANSWER\nhello foreground\n")
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("printf 'read=<%s>\\n' \"$ANSWER\"\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "read=<hello foreground>\n",
      assertion_id="sh/foreground-read",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write(
      shell_quote(@fs.realpath(@env.args()[0])) +
      " --test-helper read-line\nchild input\n",
    )
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "child input\n",
      assertion_id="sh/child-stdin",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("f() { printf 'function:%s\\n' \"$VALUE\"; }\n")
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("f\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "function:kept\n",
      assertion_id="sh/function-state",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    @fs.mkdir(work + "/sub")
    writer.text.write("cd sub\n")
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write("pwd\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      @path.Path(work).join(Path("sub")).to_string() + "\n",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.text.write(")\n")
    scenario_read_exact(
      stderr,
      work + "/../stderr.bin",
      "sh: unexpected closing token\nP> ",
    )
    writer.text.write("printf 'recovered\\n'\n")
    scenario_read_exact(
      stdout,
      work + "/../stdout.bin",
      "recovered\n",
      assertion_id="sh/recovery",
    )
    scenario_read_exact(stderr, work + "/../stderr.bin", "P> ")
    writer.close()
    let status = child.wait()
    @fs.write_text(work + "/../interactive.status.txt", status.to_string())
    assert_eq(status, 0)
    let remaining_stdout = stdout.read_all()
    let remaining_stderr = stderr.read_all()
    assert_eq(remaining_stdout, b"")
    assert_eq(remaining_stderr, b"")

    @harness.assert_observation(
      "sh/eof",
      "sh",
      {
        "status": status,
        "stdout": @harness.scenario_text(remaining_stdout),
        "stderr": @harness.scenario_text(remaining_stderr),
      },
      { "status": 0, "stdout": "", "stderr": "" },
    )
  })
  let exited = scenario_run(
    work,
    root,
    "sh",
    ["-i"],
    stdin=b"exit 7\nprintf never",
    cwd=work,
    extra_env={ "PS1": "P> ", "PS2": "C> ", "ENV": startup },
  )
  assert_eq(exited.status, 7)
  assert_eq(exited.stdout, b"")
  assert_eq(exited.stderr, b"P> ")

  @harness.assert_observation(
    "sh/exit",
    "sh",
    {
      "status": exited.status,
      "stdout": @harness.scenario_text(exited.stdout),
      "stderr": @harness.scenario_text(exited.stderr),
    },
    { "status": 7, "stdout": "", "stderr": "P> " },
  )
}
