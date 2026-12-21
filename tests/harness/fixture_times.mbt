///|
async fn set_posix_fixture_times(
  paths : Array[String],
  atime : String?,
  mtime : String?,
) -> Unit {
  let fields = if atime == mtime {
    [([], atime)]
  } else {
    [(["-a"], atime), (["-m"], mtime)]
  }
  for (flags, value) in fields {
    guard value is Some(time) else { continue }
    let result = run("touch", [..flags, "-t", time, ..paths], extra_env={
      "TZ": "UTC",
    })
    guard result.status == 0 else {
      fail("fixed timestamp fixture failed: " + @utf8.decode(result.stderr))
    }
  }
}

///|
// Paths, including Unicode and newlines, travel as JSON data. An acknowledgement
// completes each update before the next fixture entry can affect its timestamps.
let windows_fixture_times : String =
  #|$ErrorActionPreference = 'Stop'
  #|[Console]::InputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  #|function Utc($value) {
  #|  [DateTime]::SpecifyKind([DateTime]::ParseExact($value,'yyyyMMddHHmm.ss',[Globalization.CultureInfo]::InvariantCulture),[DateTimeKind]::Utc)
  #|}
  #|while ($null -ne ($line = [Console]::ReadLine())) {
  #|  try {
  #|    $r = ConvertFrom-Json -InputObject $line
  #|    foreach ($p in $r.paths) {
  #|      $item = Get-Item -LiteralPath $p -Force
  #|      if ($r.atime) { $item.LastAccessTimeUtc = (Utc $r.atime) }
  #|      if ($r.mtime) { $item.LastWriteTimeUtc = (Utc $r.mtime) }
  #|    }
  #|    [Console]::WriteLine('ok')
  #|  } catch {
  #|    [Console]::WriteLine((ConvertTo-Json -Compress -InputObject $_.Exception.Message))
  #|  }
  #|}

///|
pub async fn with_fixture_timestamps(
  cases : ArrayView[Case],
  execute : async (async (Array[String], String?, String?) -> Unit) -> Unit,
) -> Unit {
  if !(@async.platform is Windows) ||
    !cases.any(fixture => {
      fixture.files.any(file => file.atime is Some(_) || file.mtime is Some(_))
    }) {
    return execute(set_posix_fixture_times)
  }
  let (input, writer) = @process.write_to_process()
  defer writer.close()
  let (reader, output) = @process.read_from_process()
  defer reader.close()
  @async.with_task_group(group => {
    let child = spawn(
      group,
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", windows_fixture_times],
      stdin=input,
      stdout=output,
      no_console_window=true,
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    group.add_defer(() => {
      writer.close()
      child.cancel()
      @async.protect_from_cancel(() => ignore(child.wait()))
    })
    let lock = @async.Mutex()
    let mut broken = false
    execute((paths, atime, mtime) => {
      let request : Json = {
        "paths": paths,
        "atime": atime.unwrap_or(""),
        "mtime": mtime.unwrap_or(""),
      }
      lock.acquire()
      defer lock.release()
      guard !broken else { fail("fixed timestamp fixture worker disconnected") }
      let reply = @async.with_timeout(15000, () => {
        errdefer {
          broken = true
          child.cancel()
        }
        writer.text.write(request.stringify() + "\n")
        guard reader.text.read_until("\n") is Some(line) else {
          fail("unexpected end of timestamp worker output")
        }
        line.trim_end().to_owned()
      })
      guard reply == "ok" else {
        fail("fixed timestamp fixture failed: " + reply)
      }
    })
    writer.close()
    guard @async.with_timeout(15000, () => child.wait()) == 0 else {
      fail("fixed timestamp fixture worker failed")
    }
  })
}
