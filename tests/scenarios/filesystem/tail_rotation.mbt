///|
pub async fn check_tail_rotation(
  program : String,
  prefix : Array[String],
  work : String,
) -> Unit {
  let log = work + "/log"
  let moved = work + "/rotated"
  @fs.write_binary(log, b"skipped\nready\n")
  @async.with_task_group(group => {
    let (output, stdout) = @process.read_from_process()
    defer output.close()
    let (errors, stderr) = @process.read_from_process()
    defer errors.close()
    let child = @harness.spawn(
      group,
      program,
      [
        ..prefix, "--follow=name", "--retry", "--max-unchanged-stats=0", "--debug",
        "-n1", "-s0.02", "log",
      ],
      cwd=work,
      stdout~,
      stderr~,
      extra_env=@harness.controlled_environment(Map([])),
      cancel_handler=@process.hard_cancel(),
    )
    defer child.cancel()
    async fn record(expected : String) {
      assert_eq(
        @async.with_timeout(5000, () => output.text.read_until("\n")),
        Some(expected),
      )
    }
    async fn diagnostic(part : String) {
      let line = @async.with_timeout(5000, () => errors.text.read_until("\n"))
      assert_true(
        line is Some(value) && value.contains(part),
        msg="expected \{part}, got " + line.unwrap_or("end of stream"),
      )
    }
    record("ready")
    diagnostic("using polling mode")
    // Switch the name to a different directory entry for the same inode.
    let link = @harness.run("ln", [log, work + "/alias"])
    assert_eq(link.status, 0)
    @fs.symlink(work + "/next", target="alias")
    @fs.rename(work + "/next", log, replace=true)
    @fs.write_binary(
      log,
      b"alias append\n",
      append=true,
      create_mode=OpenExisting,
    )
    record("alias append")
    @fs.write_binary(work + "/next", b"replacement one\nreplacement two\n")
    @fs.rename(work + "/next", log, replace=true)
    diagnostic("has been replaced")
    record("replacement one")
    record("replacement two")
    @fs.rename(log, moved)
    diagnostic("has become inaccessible")
    @fs.write_binary(
      moved,
      b"old descriptor only\n",
      append=true,
      create_mode=OpenExisting,
    )
    @fs.write_binary(log, b"reappeared one\nreappeared two\n")
    diagnostic("has appeared")
    record("reappeared one")
    record("reappeared two")
    @fs.write_binary(log, b"short\n")
    diagnostic("file truncated")
    record("short")
    child.cancel()
    ignore(child.wait())
    assert_eq(output.read_all(), b"")
    assert_eq(errors.read_all(), b"")
  })
  for mode in ["-F", "-Ff"] {
    @async.with_task_group(group => {
      let (output, stdout) = @process.read_from_process()
      defer output.close()
      let (errors, stderr) = @process.read_from_process()
      defer errors.close()
      let child = @harness.spawn(
        group,
        program,
        [..prefix, mode, "-n0", "-s0.02", "absent"],
        cwd=work,
        stdout~,
        stderr~,
        extra_env=@harness.controlled_environment(Map([])),
        cancel_handler=@process.hard_cancel(),
      )
      defer child.cancel()
      if mode == "-Ff" {
        assert_true(
          @async.with_timeout(5000, () => errors.text.read_until("\n"))
          is Some(line) &&
          line.contains("only effective for the initial open"),
        )
      }
      assert_true(
        @async.with_timeout(5000, () => errors.text.read_until("\n"))
        is Some(line) &&
        line.contains("cannot open"),
      )
      @fs.write_binary(work + "/absent", b"first\nsecond\n")
      assert_true(
        @async.with_timeout(5000, () => errors.text.read_until("\n"))
        is Some(line) &&
        line.contains("has appeared"),
      )
      assert_eq(
        @async.with_timeout(5000, () => output.text.read_until("\n")),
        Some("first"),
      )
      assert_eq(
        @async.with_timeout(5000, () => output.text.read_until("\n")),
        Some("second"),
      )
      if mode == "-Ff" {
        @fs.rename(work + "/absent", work + "/original")
        @fs.write_text(work + "/absent", "different file\n")
        @fs.write_text(
          work + "/original",
          "original file\n",
          append=true,
          create_mode=OpenExisting,
        )
        assert_eq(
          @async.with_timeout(5000, () => output.text.read_until("\n")),
          Some("original file"),
        )
      }
      child.cancel()
      ignore(child.wait())
      assert_eq(output.read_all(), b"")
      assert_eq(errors.read_all(), b"")
    })
    @fs.remove(work + "/absent")
  }
  if @async.platform is Linux {
    @async.with_timeout(5000, () => check_tail_writers(program, prefix, work))
  }
}

///|
async fn check_tail_writers(
  program : String,
  prefix : Array[String],
  work : String,
) -> Unit {
  let log = work + "/writers"
  @fs.write_text(log, "ready\n")
  @async.with_task_group(group => {
    async fn writer() {
      let (stdin, input) = @process.write_to_process()
      let child = @harness.spawn(
        group,
        "/bin/cat",
        [],
        stdin~,
        stdout=@process.redirect_to_file(
          log,
          append=true,
          create_mode=OpenExisting,
        ),
        cancel_handler=@process.hard_cancel(),
      )
      group.add_defer(() => {
        input.close()
        child.cancel()
      })
      (child, input)
    }
    let (first, a) = writer()
    let (second, b) = writer()
    let (output, stdout) = @process.read_from_process()
    defer output.close()
    let (errors, stderr) = @process.read_from_process()
    defer errors.close()
    let child = @harness.spawn(
      group,
      program,
      [
        ..prefix,
        "-f",
        "-s.01",
        "--pid=\{first.pid}",
        "--pid=\{second.pid}",
        "writers",
      ],
      cwd=work,
      stdout~,
      stderr~,
      cancel_handler=@process.hard_cancel(),
    )
    defer child.cancel()
    assert_eq(output.text.read_until("\n"), Some("ready"))
    a.text.write("first\n")
    a.close()
    assert_eq(first.wait(), 0)
    assert_eq(output.text.read_until("\n"), Some("first"))
    // The second writer is still live after the first has been reaped.
    b.text.write("second\n")
    assert_eq(output.text.read_until("\n"), Some("second"))
    b.text.write("final\n")
    b.close()
    assert_eq(second.wait(), 0)
    assert_eq(child.wait(), 0)
    assert_eq(output.read_all(), b"final\n")
    assert_eq(errors.read_all(), b"")
  })
}
