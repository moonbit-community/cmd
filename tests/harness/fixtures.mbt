///|
fn expand_native_path_templates(
  value : String,
  root : String,
  windows : Bool,
) -> String {
  let native_root = if windows {
    root.replace_all(old="/", new="\\")
  } else {
    root
  }
  value
  .replace_all(old="${WORK_NATIVE}", new=native_root)
  .replace_all(old="${PATH_SEPARATOR}", new=if windows { "\\" } else { "/" })
}

///|
pub fn expand_text(
  value : String,
  root : String,
  http_base? : String,
) -> String {
  if !value.contains("${") {
    return value
  }
  let expanded = expand_native_path_templates(
      value,
      root,
      @async.platform is Windows,
    )
    .replace_all(old="${WORK}", new=root)
    .replace_all(old="${STDIN_CHILD}", new=option_child_source("stdin"))
    .replace_all(old="${PRINTF_CHILD}", new=option_child_source("printf"))
    .replace_all(old="${PRINTENV_CHILD}", new=option_child_source("printenv"))
    .replace_all(old="${FALSE_CHILD}", new=option_child_source("false"))
    .replace_all(old="${PWD_CHILD}", new=option_child_source("pwd"))
    .replace_all(old="${RG_PREPROCESSOR}", new=option_child_path())
  match http_base {
    Some(base) => expanded.replace_all(old="${HTTP_BASE}", new=base)
    None => expanded
  }
}

///|
pub fn expand_args(
  args : ArrayView[String],
  root : String,
  http_base? : String,
) -> Array[String] {
  let result : Array[String] = []
  for arg in args {
    match arg {
      "${PRINTF_CHILD}" => result.append(option_child_words("printf"))
      "${STDIN_CHILD}" => result.append(option_child_words("stdin"))
      "${PRINTENV_CHILD}" => result.append(option_child_words("printenv"))
      "${FALSE_CHILD}" => result.append(option_child_words("false"))
      "${PWD_CHILD}" => result.append(option_child_words("pwd"))
      _ => result.push(expand_text(arg, root, http_base?))
    }
  }
  result
}

///|
pub fn expand_environment(
  values : Map[String, String],
  root : String,
  http_base? : String,
) -> Map[String, String] {
  let expanded : Map[String, String] = Map([])
  for name, value in values {
    expanded[name] = expand_text(value, root, http_base?)
  }
  expanded
}

///|
pub fn expand_fixture_content(content : Bytes, http_base? : String) -> Bytes {
  guard http_base is Some(base) && content.find(b"${HTTP_BASE}") is Some(_) else {
    return content
  }
  let text = @utf8.decode(content) catch { _ => return content }
  @utf8.encode(text.replace_all(old="${HTTP_BASE}", new=base))
}

///|
fn windows_link_observation(
  data : Bytes,
  root : String,
) -> (String, String) raise {
  let value = @json.parse(@utf8.decode(data))
  guard value is { "kind": String(kind), "target": String(target), .. } &&
    (kind == "SymbolicLink" || kind == "Junction") &&
    target != "" else {
    fail("Windows link observer did not return a link type and target")
  }
  let target = target.replace_all(old="\\", new="/")
  let target = if target.has_prefix("//?/") {
    target[4:].to_owned()
  } else {
    target
  }
  let root = root.replace_all(old="\\", new="/")
  let prefix = root + "/"
  let target = if target.to_lower().has_prefix(prefix.to_lower()) {
    "${WORK}/" + target[prefix.length():].to_owned()
  } else {
    target
  }
  (kind, target)
}

///|
// PowerShell startup shares the observation budget with Get-Item. Record
// child timestamps on stderr so pipe delays do not distort script timings.
pub async fn run_windows_link_observer(
  script : String,
  extra_env~ : Map[String, String],
) -> TimedRun {
  let prelude =
    #|$ErrorActionPreference = 'Stop'
    #|[Console]::Error.WriteLine("entered_ms=$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())")
    #|[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
  let done =
    #|[Console]::Error.WriteLine("completed_ms=$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())")
  let timings = { "started": @async.now() }
  let result = run_with_deadline(
    "powershell.exe",
    [
      "-NoProfile",
      "-NonInteractive",
      "-Command",
      prelude + "\n" + script + "\n" + done,
    ],
    60000,
    extra_env~,
    timings~,
  )
  timings["cleanup_done"] = @async.now()
  let diagnostic : Json = {
    "observer": "windows-link",
    "paths": @json.to_json(extra_env),
    "unix_ms": @json.to_json(timings),
    "timed_out": result.timed_out,
    "cleanup_error": @json.to_json(result.cleanup_error),
    "status": result.output.status,
    "stderr": @utf8.decode_lossy(result.output.stderr),
    "stdout": @utf8.decode_lossy(result.output.stdout),
  }
  println(diagnostic.stringify())
  result
}

///|
async fn observe_windows_link(path : String, root : String) -> (String, String) {
  // A fixed host observer collects properties unavailable through public fs.
  // The path is data in the child environment, never PowerShell source.
  let script =
    #|$item = Get-Item -LiteralPath $env:MOONCMD_OBSERVED_LINK -Force
    #|[pscustomobject]@{kind=$item.LinkType; target=@($item.Target)[0]} | ConvertTo-Json -Compress
  let result = run_windows_link_observer(
    script,
    extra_env=Map([("MOONCMD_OBSERVED_LINK", path)]),
  ) catch {
    error => fail("required Windows link observer unavailable: \{error}")
  }
  if result.cleanup_error is Some(error) {
    fail("Windows link observer cleanup failed: " + error)
  }
  if result.timed_out {
    fail("Windows link observer deadline expired")
  }
  guard result.output.status == 0 else {
    fail(
      "required Windows link observer failed: " +
      @utf8.decode_lossy(result.output.stderr),
    )
  }
  windows_link_observation(result.output.stdout, root)
}

///|
pub async fn prepare_fixture(
  root : String,
  fixture : Case,
  http_base? : String,
  reference_root? : String,
  set_times? : async (Array[String], String?, String?) -> Unit,
) -> Unit {
  if fixture.files.is_empty() {
    return
  }
  let roots = match reference_root {
    Some(other) => [root, other]
    None => [root]
  }
  let prepare = async fn(set_times) {
    if roots.length() > 1 && fixture.delay_ms.unwrap_or(0) > 0 {
      // Preserve the declared spacing within each independently prepared tree.
      for root in roots {
        prepare_files([root], fixture, set_times, http_base?)
      }
    } else {
      prepare_files(roots, fixture, set_times, http_base?)
    }
  }
  match set_times {
    Some(set_times) => prepare(set_times)
    None => with_fixture_timestamps([fixture], prepare)
  }
}

///|
async fn prepare_files(
  roots : Array[String],
  fixture : Case,
  set_times : async (Array[String], String?, String?) -> Unit,
  http_base? : String,
) -> Unit {
  for file in fixture.files {
    guard safe_relative_path(file.path) else {
      fail("unsafe fixture path: \{file.path}")
    }
    let mut shared : Bytes? = None
    let paths = []
    for root in roots {
      let destination = @path.Path(root).join(Path(file.path)).to_string()
      create_fixture_entry(root, destination, file, () => {
        if shared is Some(bytes) {
          return bytes
        }
        let bytes = expand_fixture_content(
          input_bytes(
            file.content_hex,
            file.content_text.map(text => expand_text(text, root, http_base?)),
            file.path,
          ),
          http_base?,
        )
        if roots.length() > 1 && !file.content_text.unwrap_or("").contains("${") {
          shared = Some(bytes)
        }
        bytes
      })
      paths.push(destination)
    }
    if file.atime is Some(_) || file.mtime is Some(_) {
      set_times(paths, file.atime, file.mtime)
    }
    if fixture.delay_ms is Some(delay) && delay > 0 {
      @async.sleep(delay)
    }
  }
  for root in roots {
    for file in fixture.files {
      if file.readable is Some(expected) {
        let destination = @path.Path(root).join(Path(file.path)).to_string()
        let actual = @fs.can_read(destination)
        guard actual == expected else {
          fail(
            "fixture precondition: \{fixture.id}: \{file.path}: readable=\{expected}, observed=\{actual}",
          )
        }
      }
    }
  }
}

///|
async fn create_fixture_entry(
  root : String,
  destination : String,
  file : FixtureFile,
  contents : () -> Bytes raise,
) -> Unit {
  let parent = @path.Path(destination).dirname().to_string()
  if file.kind is Some(kind) && kind != "file" && !@fs.exists(parent) {
    @fs.mkdir(parent, recursive=true, allow_existing=true)
  }
  match file.kind {
    Some("symlink") => {
      guard file.target is Some(target) && safe_symlink_target(target) else {
        fail("unsafe symlink target")
      }
      @fs.symlink(target~, destination)
    }
    Some("symbolic-link") | Some("junction") => {
      guard file.target is Some(target) && safe_symlink_target(target) else {
        fail("unsafe link target")
      }
      let junction = file.kind == Some("junction")
      if junction {
        guard @async.platform is Windows else {
          fail("junction fixture requires Windows")
        }
        let target_path = @path.Path(parent).join(Path(target)).to_string()
        guard @fs.kind(target_path, follow_symlink=false) == Directory else {
          fail("junction fixture requires an existing directory target")
        }
        @fs.symlink(
          target=@fs.realpath(target_path),
          destination,
          force_symlink=false,
        )
      } else {
        @fs.symlink(target~, destination, force_symlink=true)
      }
      if @async.platform is Windows {
        let (kind, _) = observe_windows_link(destination, root)
        guard kind == (if junction { "Junction" } else { "SymbolicLink" }) else {
          fail("Windows fixture created the wrong link type")
        }
      }
    }
    Some("directory") =>
      // A prior child fixture may have created this owned parent implicitly.
      // Its explicit declaration can set the final timestamps below.
      if @fs.exists(destination) {
        guard @fs.kind(destination, follow_symlink=false) is Directory else {
          fail("directory fixture already exists with a different kind")
        }
        guard file.mode is None else {
          fail(
            "an implicit parent declaration can set timestamps but cannot override its creation mode",
          )
        }
      } else {
        @fs.mkdir(destination, recursive=true, permission?=file.mode)
      }
    Some("pipe") => {
      guard !(@async.platform is Windows) else {
        fail("POSIX FIFO fixture requires a POSIX host")
      }
      // Fixture setup only. Product metadata predicates never delegate to
      // this host utility and must not open the resulting pipe.
      let setup = run("/usr/bin/mkfifo", [destination])
      guard setup.status == 0 && setup.stderr == b"" else {
        fail("required FIFO fixture setup failed")
      }
      guard @fs.kind(destination, follow_symlink=false) == Pipe else {
        fail("FIFO fixture did not create an actual pipe")
      }
    }
    Some("hardlink") => {
      guard file.target is Some(target) && safe_relative_path(target) else {
        fail("unsafe hardlink target")
      }
      guard !(@async.platform is Windows) else {
        fail("hardlink fixture observation unavailable on Windows")
      }
      let link = run("ln", [
        @path.Path(root).join(Path(target)).to_string(),
        destination,
      ])
      guard link.status == 0 else { fail("host hardlink fixture failed") }
    }
    _ => {
      let bytes = contents()
      // Readers see these temporary inputs after close. Only a missing parent
      // requires an extra filesystem operation before opening the file.
      let open_output = async fn() {
        @fs.open(
          destination,
          mode=WriteOnly,
          create_mode=CreateOrTruncate,
          sync=NoSync,
          permission?=file.mode,
        )
      }
      let output = open_output() catch {
        @os_error.OsError(NotFound, ..) => {
          @fs.mkdir(parent, recursive=true, allow_existing=true)
          open_output()
        }
        err => raise err
      }
      defer output.close()
      output.write(bytes)
    }
  }
}

///|
pub fn is_network_case(fixture : Case) -> Bool {
  fixture.needs_http() || fixture.needs_https()
}

///|
pub fn Case::needs_https(self : Case) -> Bool {
  self.args.any(arg => arg.contains("${HTTPS_BASE}"))
}

///|
pub fn Case::needs_http(self : Case) -> Bool {
  self.args.any(arg => arg.contains("${HTTP_BASE}")) ||
  self.stdin_text.unwrap_or("").contains("${HTTP_BASE}") ||
  self.environment.values().any(value => value.contains("${HTTP_BASE}")) ||
  self.files.any(file => {
    file.content_text.unwrap_or("").contains("${HTTP_BASE}") ||
    file.content_hex
    .unwrap_or("")
    .to_lower()
    .contains("247b485454505f424153457d")
  })
}

///|
fn kind_name(kind : @fs.FileKind) -> String {
  match kind {
    Regular => "file"
    Directory => "directory"
    SymLink => "symlink"
    BlockDevice => "block-device"
    CharDevice => "character-device"
    Pipe => "pipe"
    Socket => "socket"
    Console => "console"
    _ => "unknown"
  }
}

///|
#derive(Debug)
pub(all) struct SnapshotEntry {
  path : String
  kind : String
  content : Bytes
  metadata : Map[String, String]
}

///|
async fn snapshot_into(
  root : String,
  relative : String,
  entries : Array[SnapshotEntry],
  observe : ArrayView[String],
  stat_path : String,
  readlink_path : String,
) -> Unit {
  let directory = if relative == "" {
    root
  } else {
    @path.Path(root).join(Path(relative)).to_string()
  }
  let names = @fs.readdir(
    directory,
    include_hidden=true,
    include_special=false,
    sort=true,
  )
  for name in names {
    let child_relative = if relative == "" {
      name
    } else {
      relative + "/" + name
    }
    let child = @path.Path(root).join(Path(child_relative)).to_string()
    let kind = @fs.kind(child, follow_symlink=false)
    // Collect metadata before content: reading a file can update its atime.
    let metadata : Map[String, String] = Map([])
    for dimension in observe {
      match dimension {
        "mode" | "identity" => {
          guard !(@async.platform is Windows) else {
            fail("required observation unavailable: \{dimension}")
          }
          let format = if @async.platform is MacOS {
            if dimension == "mode" {
              "%Op"
            } else {
              "%d:%i"
            }
          } else if dimension == "mode" {
            "%a"
          } else {
            "%d:%i"
          }
          let flag = if @async.platform is MacOS { "-f" } else { "-c" }
          let result = run(stat_path, [flag, format, child]) catch {
            error =>
              fail("required observation unavailable: \{dimension}: \{error}")
          }
          guard result.status == 0 else {
            fail("host stat failed: \{dimension}")
          }
          let observed = @utf8.decode(result.stdout).trim().to_owned()
          metadata[dimension] = if @async.platform is MacOS &&
            dimension == "mode" {
            (@string.parse_int(observed, radix=8) & 0o7777).to_string(radix=8)
          } else {
            observed
          }
        }
        "symlink-target" =>
          if kind == SymLink {
            if @async.platform is Windows {
              let (_, target) = observe_windows_link(child, root)
              metadata[dimension] = target
            } else {
              let result = run(readlink_path, [child]) catch {
                error =>
                  fail(
                    "required observation unavailable: symlink-target: \{error}",
                  )
              }
              guard result.status == 0 else { fail("host readlink failed") }
              let target = @utf8.decode(result.stdout)
              metadata[dimension] = if target.has_suffix("\n") {
                target[:target.length() - 1].to_owned()
              } else {
                target
              }
            }
          }
        "atime" => {
          let time = @fs.atime(child, follow_symlink=false)
          metadata[dimension] = "\{time.sec()}:\{time.subsec_nanos()}"
        }
        "mtime" => {
          let time = @fs.mtime(child, follow_symlink=false)
          metadata[dimension] = "\{time.sec()}:\{time.subsec_nanos()}"
        }
        "ctime" => {
          let time = @fs.ctime(child, follow_symlink=false)
          metadata[dimension] = "\{time.sec()}:\{time.subsec_nanos()}"
        }
        "size" =>
          if kind == Regular {
            metadata[dimension] = @fs.file_size(child).to_string()
          }
        "content" | "type" => ()
        _ => fail("unknown observation dimension: \{dimension}")
      }
    }
    entries.push({
      path: child_relative,
      kind: kind_name(kind),
      content: b"",
      metadata,
    })
    if kind == Directory {
      snapshot_into(
        root, child_relative, entries, observe, stat_path, readlink_path,
      )
    }
  }
}

///|
async fn snapshot_content(path : String, sync_timestamp~ : Bool) -> Bytes {
  if !sync_timestamp {
    return @fs.read_binary(path)
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let bytes = file.read_all()
  file.sync(only_data=false)
  bytes
}

///|
pub async fn snapshot(
  root : String,
  observe~ : ArrayView[String] = [],
  content~ : Bool = true,
  baseline~ : Bool = false,
  preserve_identity~ : Bool = false,
  stat_path~ : String = "stat",
  readlink_path~ : String = "readlink",
  unreadable_inputs~ : ArrayView[String] = [],
  archive_outputs~ : ArrayView[String] = [],
  tar_record_outputs~ : ArrayView[String] = [],
) -> Array[SnapshotEntry] {
  let entries : Array[SnapshotEntry] = []
  snapshot_into(root, "", entries, observe, stat_path, readlink_path)
  // Read content only after every path's metadata is captured. Otherwise
  // reading one hard-link name could change a later alias's observed atime.
  for index in 0..<entries.length() {
    let entry = entries[index]
    if content && entry.kind == "file" {
      if archive_outputs.contains(entry.path) {
        let members = read_archive_members(root, entry.path)
        entries[index] = {
          ..entry,
          content: @utf8.encode(ToJson::to_json(members).stringify()),
        }
        continue
      }
      let path = @path.Path(root).join(Path(entry.path)).to_string()
      let sync_timestamp = baseline && observe.contains("atime")
      let content = snapshot_content(path, sync_timestamp~) catch {
        @os_error.OsError(AccessDenied, ..) if unreadable_inputs.contains(
            entry.path,
          ) => {
          guard entry.metadata.get("mode") is Some(octal) else {
            fail("reading a locked fixture requires its observed POSIX mode")
          }
          let mode = @string.parse_int(octal, radix=8)
          @fs.chmod(path, mode | 0o400)
          defer @async.protect_from_cancel(() => @fs.chmod(path, mode))
          snapshot_content(path, sync_timestamp~)
        }
        error => raise error
      }
      let observed = if tar_record_outputs.contains(entry.path) {
        @utf8.encode(Json((content.length(), tar_records(content))).stringify())
      } else {
        content
      }
      entries[index] = { ..entry, content: observed, }
    }
  }
  // Only the baseline includes accesses caused by preparing its content
  // observation. Those reads synchronize timestamps before this resampling:
  // otherwise a delayed observer update could look like a candidate mutation.
  // The final snapshot retains atime measured before reading content.
  if content && baseline && observe.contains("atime") {
    for entry in entries {
      let time = @fs.atime(
        @path.Path(root).join(Path(entry.path)).to_string(),
        follow_symlink=false,
      )
      entry.metadata["atime"] = "\{time.sec()}:\{time.subsec_nanos()}"
    }
  }
  // Independent fixtures compare their identity relations. Before/after
  // rejection checks preserve device/inode values to detect file replacement.
  if !preserve_identity && observe.contains("identity") {
    normalize_identities(entries)
  }
  entries
}

///|
fn normalize_identities(entries : ArrayView[SnapshotEntry]) -> Unit {
  let representatives : Map[String, String] = Map([])
  for entry in entries {
    if entry.metadata.get("identity") is Some(identity) {
      entry.metadata["identity"] = representatives.get_or_init(identity, () => {
        entry.path
      })
    }
  }
}

///|
pub fn snapshots_equal(
  left : ArrayView[SnapshotEntry],
  right : ArrayView[SnapshotEntry],
) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for index in 0..<left.length() {
    let a = left[index]
    let b = right[index]
    if a.path != b.path ||
      a.kind != b.kind ||
      !bytes_equal(a.content, b.content) ||
      a.metadata != b.metadata {
      return false
    }
  }
  true
}

///|
/// Produce a deterministic, byte-oriented representation for filesystem
/// comparisons. Metadata keys are sorted so the representation is independent
/// of map insertion order.
pub fn snapshot_fingerprint(entries : ArrayView[SnapshotEntry]) -> String {
  let digits = "0123456789abcdef"
  let lines = StringBuilder()
  for entry in entries {
    lines.write(entry.path)
    lines.write("\t")
    lines.write(entry.kind)
    lines.write("\t")
    for byte in entry.content {
      let value = byte.to_int()
      lines.write_char(digits[value >> 4].unsafe_to_char())
      lines.write_char(digits[value & 0xF].unsafe_to_char())
    }
    let keys : Array[String] = []
    for key, _ in entry.metadata {
      keys.push(key)
    }
    keys.sort()
    for key in keys {
      lines.write("\t")
      lines.write(key)
      lines.write("=")
      lines.write(entry.metadata[key])
    }
    lines.write("\n")
  }
  lines.to_string()
}

///|
pub fn normalize_text(
  data : Bytes,
  field : String,
  rules : ArrayView[Normalization],
  temporary_root : String,
) -> Bytes {
  if !rules.any(rule => rule.field == field) {
    return data
  }
  let mut text = @utf8.decode(data) catch { _ => return data }
  let normalize_separators = rules.any(rule => {
    rule.field == field && rule.rule == "path-separator"
  })
  let temporary_root = if normalize_separators {
    text = text.replace_all(old="\\", new="/")
    temporary_root.replace_all(old="\\", new="/")
  } else {
    temporary_root
  }
  for rule in rules {
    if rule.field == field {
      match rule.rule {
        "pr-page-time" => text = normalize_page_times(text)
        "temporary-path" =>
          text = text.replace_all(old=temporary_root, new="<TMP>")
        "path-separator" => text = text.replace_all(old="\\", new="/")
        "working-directory" =>
          text = text
            .replace_all(old=temporary_root, new="<WORK>")
            .replace_all(old="/work", new="<WORK>")
        _ => ()
      }
    }
  }
  @utf8.encode(text)
}

///|
pub extend SnapshotEntry with @debug.Debug::{to_repr}
