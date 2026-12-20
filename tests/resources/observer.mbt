///|
const SAMPLE_INTERVAL_MS : Int32 = 100

///|
// Direct-child observations; no benchmark statistics or coverage claims.
#derive(ToJson)
priv struct Observation {
  status : Int32?
  elapsed_us : Double
  first_output_us : Double?
  kernel_peak_rss_bytes : Int64?
  sampled_rss_bytes : Int64
  sampled_temp_bytes : Int64
  sampled_temp_allocated_bytes : Int64
  sampled_temp_files : Int32
  residual_temp_files : Int32
  residual_temp_entries : Int32
  residual_temp_bytes : Int64
  output_bytes : Int64
  timed_out : Bool
}

///|
priv struct Samples {
  mut first : Double?
  mut rss : Int64
  mut temp : Int64
  mut allocated : Int64
  mut files : Int32
}

///|
async fn tree_size(path : String) -> (Int64, Int32) {
  let mut bytes = 0L
  let mut files = 0
  for name in @fs.readdir(path) {
    let child = path + "/" + name
    match @fs.kind(child, follow_symlink=false) {
      Directory => {
        let (size, count) = tree_size(child)
        bytes += size
        files += count
      }
      Regular => {
        bytes += @fs.file_size(child)
        files += 1
      }
      _ => ()
    }
  }
  (bytes, files)
}

///|
fn first_number(text : String) -> Int64? {
  guard text.split("\n").next() is Some(line) else { return None }
  guard line.split("\t").next() is Some(value) else { return None }
  Some(@string.parse_int64(value.trim())) catch {
    _ => None
  }
}

///|
async fn observe(
  program : String,
  args : Array[String],
  input : String,
  directory : String,
  timeout : Int32,
  kernel~ : Bool = false,
) -> Observation {
  @fs.mkdir(directory)
  let effects = directory + "/effects"
  let temporary = directory + "/temporary"
  @fs.mkdir(effects)
  @fs.mkdir(temporary)
  let samples : Samples = {
    first: None,
    rss: 0L,
    temp: 0L,
    allocated: 0L,
    files: 0,
  }
  let environment = Map([
    ("LC_ALL", "C"),
    ("LANG", "C"),
    ("TZ", "UTC"),
    ("TMPDIR", temporary + "/"),
    ("TMP", temporary),
    ("TEMP", temporary),
  ])
  let (status, elapsed_us, kernel_peak_rss_bytes) = if kernel {
    let started = @bench.monotonic_clock_start()
    // Known completed profiles only: the CI step owns the overall deadline.
    let status = @process.run(
        "/usr/bin/time",
        [
          "-q",
          "-f",
          "%M",
          "-o",
          directory + "/rusage.txt",
          "--",
          program,
          ..args,
        ],
        cwd=effects,
        extra_env=environment,
        stdin=FromFile(input),
        stdout=ToFile(directory + "/stdout"),
        stderr=ToFile(directory + "/stderr"),
      ).exit_code
    let elapsed_us = @bench.monotonic_clock_end(started)
    let rss = @string.parse_int64(
      @fs.read_text(directory + "/rusage.txt").trim(),
    )
    (Some(status), elapsed_us, Some(rss * 1024L))
  } else {
    let capture = @fs.create(directory + "/stdout")
    defer capture.close()
    let errors = @process.redirect_to_file(directory + "/stderr")
    defer errors.close()
    let stdin = @process.redirect_from_file(input)
    defer stdin.close()
    let started = @bench.monotonic_clock_start()
    let completed = @async.with_timeout_opt(timeout, () => {
      let mut result = None
      @async.with_task_group(group => {
        let child = @process.spawn(
          group,
          program,
          args,
          stdin=Shared(stdin),
          stdout=Collect,
          stderr=Shared(errors),
          cwd=effects[:],
          extra_env=environment,
          cancel_handler=@process.hard_cancel(),
        )
        group.add_defer(() => child.stdout.close())
        let consume = group.spawn(() => {
          while child.stdout.read() is Some(bytes) {
            if samples.first is None {
              samples.first = Some(@bench.monotonic_clock_end(started))
            }
            capture.write(bytes)
          }
        })
        // Sampling ends with the child and its output. Waiting for the next
        // poll here would add up to a whole interval to the child deadline.
        group.spawn_bg(no_wait=true, () => {
          for ;; {
            let rss = @process.run(
              "/bin/ps",
              ["-o", "rss=", "-p", child.pid.to_string()],
              stdout=Collect,
              stderr=Discard,
            )
            if rss.exit_code == 0 &&
              first_number(rss.stdout_text()) is Some(value) {
              samples.rss = samples.rss.max(value * 1024)
            }
            let sizes = tree_size(temporary) catch {
              @os_error.OsError(NotFound, ..) => (0L, 0) // A temporary file disappeared during the walk.
              error => raise error
            }
            samples.temp = samples.temp.max(sizes.0)
            samples.files = samples.files.max(sizes.1)
            let allocated = @process.run(
              "/usr/bin/du",
              ["-sk", temporary],
              stdout=Collect,
              stderr=Discard,
            )
            if allocated.exit_code == 0 &&
              first_number(allocated.stdout_text()) is Some(value) {
              samples.allocated = samples.allocated.max(value * 1024)
            }
            if tree_size(effects).0 > 0L && samples.first is None {
              samples.first = Some(@bench.monotonic_clock_end(started))
            }
            @async.sleep(SAMPLE_INTERVAL_MS)
          }
        })
        let status = child.wait()
        consume.wait()
        result = Some((status, @bench.monotonic_clock_end(started)))
      })
      result.unwrap()
    })
    match completed {
      Some((status, elapsed)) => (Some(status), elapsed, None)
      None => (None, @bench.monotonic_clock_end(started), None)
    }
  }
  let residual = tree_size(temporary)
  {
    status,
    elapsed_us,
    first_output_us: samples.first,
    kernel_peak_rss_bytes,
    sampled_rss_bytes: samples.rss,
    sampled_temp_bytes: samples.temp,
    sampled_temp_allocated_bytes: samples.allocated,
    sampled_temp_files: samples.files,
    residual_temp_files: residual.1,
    residual_temp_entries: @fs.readdir(temporary).length(),
    residual_temp_bytes: residual.0,
    output_bytes: @fs.file_size(directory + "/stdout"),
    timed_out: status is None,
  }
}
