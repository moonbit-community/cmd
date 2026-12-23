///|
async fn lifecycle_oracle_profile(root : String) -> (String, OracleProfile) {
  let recipe = "ARG fixture-oracle_VERSION=1.0\nARG fixture-oracle_SHA256=" +
    sha256_text("source fixture") +
    "\n"
  let inventory_recipe = "lifecycle fixture inventory recipe\n"
  let versions = "fixture-oracle 1.0\n"
  @fs.write_text(root + "/Dockerfile", recipe)
  @fs.write_text(root + "/versions.sh", inventory_recipe)
  @fs.write_text(root + "/entrypoint.sh", "fixture entrypoint\n")
  let profile : OracleProfile = {
    schema: 1,
    id: "lifecycle-oracle",
    profile_version: 1,
    image: "lifecycle-oracle:fixture",
    base_image_digest: "sha256:" + sha256_text("base fixture"),
    image_digest: "sha256:" + sha256_text("image fixture"),
    versions,
    versions_sha256: sha256_text(versions),
    dockerfile_sha256: sha256_text(recipe),
    versions_script_sha256: sha256_text(inventory_recipe),
    entrypoint_sha256: sha256_text("fixture entrypoint\n"),
    sources: [
      {
        project: "fixture-oracle",
        version: "1.0",
        sha256: sha256_text("source fixture"),
      },
    ],
  }
  let path = root + "/profile.json"
  @fs.write_text(path, canonical_json(ToJson::to_json(profile)))
  (path, profile)
}

///|
async test "missing Docker is an oracle infrastructure failure" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-missing-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (profile_path, profile) = lifecycle_oracle_profile(root)
  try
    verify_oracle_image(
      profile.image,
      docker_path=root + "/missing-docker",
      profile_path~,
    )
  catch {
    error =>
      assert_true(
        error.to_string().contains("oracle image inspect unavailable"),
      )
  } noraise {
    _ => fail("a missing Docker executable must reject oracle verification")
  }
  assert_true(@fs.exists(profile_path))
}

///|
async test "oracle digest mismatch stops before inventory execution" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-digest-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (profile_path, profile) = lifecycle_oracle_profile(root)
  let calls : Array[Array[String]] = []
  try
    verify_oracle_image_with(profile.image, profile_path, args => {
      calls.push(args.copy())
      {
        status: 0,
        stdout: @utf8.encode("sha256:" + sha256_text("wrong image") + "\n"),
        stderr: b"",
      }
    })
  catch {
    error =>
      assert_true(error.to_string().contains("oracle image digest mismatch"))
  } noraise {
    _ => fail("a mismatched image must reject oracle verification")
  }
  assert_eq(calls.length(), 1)
  assert_eq(calls[0], ["image", "inspect", "--format={{.Id}}", profile.image])
}

///|
async test "oracle version mismatch retains immutable inventory selection" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-version-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (profile_path, profile) = lifecycle_oracle_profile(root)
  let calls : Array[Array[String]] = []
  try
    verify_oracle_image_with(profile.image, profile_path, args => {
      calls.push(args.copy())
      {
        status: 0,
        stdout: @utf8.encode(
          if args[0] == "image" {
            profile.image_digest + "\n"
          } else {
            "changed inventory\n"
          },
        ),
        stderr: b"",
      }
    })
  catch {
    error =>
      assert_true(
        error.to_string().contains("oracle version inventory mismatch"),
      )
  } noraise {
    _ => fail("a changed version inventory must reject oracle verification")
  }
  assert_eq(calls.length(), 2)
  assert_eq(calls[1], [
    "run",
    "--rm",
    profile.image_digest,
    "/usr/local/bin/versions.sh",
  ])
}

///|
async test "oracle inventory failure is never an accepted identity" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-inventory-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (profile_path, profile) = lifecycle_oracle_profile(root)
  let original = @fs.read_binary(profile_path)
  for status in [0, 27] {
    let execute : async (Array[String]) -> RunResult = args => {
      if args[0] == "image" {
        {
          status: 0,
          stdout: @utf8.encode(profile.image_digest + "\n"),
          stderr: b"",
        }
      } else {
        {
          status,
          stdout: @utf8.encode(profile.versions),
          stderr: b"inventory observer failed",
        }
      }
    }
    for seal in [false, true] {
      try {
        if seal {
          seal_oracle_profile_with(profile_path, profile.image_digest, execute)
        } else {
          ignore(verify_oracle_image_with(profile.image, profile_path, execute))
        }
      } catch {
        error =>
          assert_true(error.to_string().contains("inventory observer failed"))
      } noraise {
        _ => fail("a failed inventory observer must not produce an identity")
      }
      assert_eq(@fs.read_binary(profile_path), original)
    }
  }
}

///|
async test "matching local recipes cannot seal a stale or incomplete oracle image" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-image-recipe-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (profile_path, profile) = lifecycle_oracle_profile(root)
  for
    defect in [
      "missing recipe", "stale recipe", "stale inventory recipe", "stale entrypoint",
    ] {
    let original = @fs.read_binary(profile_path)
    try
      verify_oracle_image_with(profile.image, profile_path, args => {
        if args[0] == "image" {
          return {
            status: 0,
            stdout: @utf8.encode(profile.image_digest + "\n"),
            stderr: b"",
          }
        }
        if args.get(3) != Some("/bin/cat") {
          return {
            status: 0,
            stdout: @utf8.encode(profile.versions),
            stderr: b"",
          }
        }
        let file = @path.Path(args.last().unwrap()).basename().to_owned()
        if file == "Dockerfile" && defect == "missing recipe" {
          return { status: 1, stdout: b"", stderr: b"missing image recipe", }
        }
        let stale = match file {
          "Dockerfile" => "stale recipe"
          "versions.sh" => "stale inventory recipe"
          "entrypoint.sh" => "stale entrypoint"
          _ => fail("unknown oracle image input")
        }
        let stdout = if defect == stale {
          b"obsolete recipe\n"
        } else {
          @fs.read_binary(root + "/" + file)
        }
        { status: 0, stdout, stderr: b"", }
      })
    catch {
      error =>
        assert_true(
          error
          .to_string()
          .contains("oracle image does not contain the reviewed recipe"),
        )
    } noraise {
      _ => fail("a digest and local recipe do not prove image contents")
    }
    assert_eq(@fs.read_binary(profile_path), original)
  }
}

///|
async test "oracle inventories retain missing executable failures hidden by pipelines" {
  let root = @fs.tmpdir(prefix="mooncmd-oracle-inventory-complete-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let (_, profile) = lifecycle_oracle_profile(root)
  let markers = [
    ("SED", "sed (GNU sed) 4.9"),
    ("PROCPS", "free from procps-ng 4.0.4"),
    ("RIPGREP", "ripgrep 15.1.0"),
    ("UTIL_LINUX", "hexdump from util-linux 2.40"),
    ("UTIL_LINUX", "column from util-linux 2.40"),
    ("UTIL_LINUX", "rev from util-linux 2.40"),
    ("FINDUTILS", "find (GNU findutils) 4.10.0"),
    ("FINDUTILS", "xargs (GNU findutils) 4.10.0"),
    ("TYPST", "typst 0.15.1"),
  ]
  let sources = ["SED", "PROCPS", "RIPGREP", "UTIL_LINUX", "FINDUTILS", "TYPST"].map(project => {
      project,
      version: "fixture",
      sha256: sha256_text(project),
    },
  )
  let versions = markers.map(pair => pair.1).join("\n") + "\n"
  let complete = {
    ..profile,
    sources,
    versions,
    versions_sha256: sha256_text(versions),
  }
  assert_true(oracle_profile_errors(complete).is_empty())
  for (project, marker) in markers {
    let versions = markers
      .filter(pair => pair.1 != marker)
      .map(pair => pair.1)
      .join("\n") +
      "\n"
    let missing = {
      ..complete,
      versions,
      versions_sha256: sha256_text(versions),
    }
    assert_true(
      oracle_profile_errors(missing).contains(
        "oracle inventory is missing " + project + " executable output",
      ),
    )
  }
}

///|
async test "missing metadata observer never produces a partial snapshot" {
  if host_platform() == "windows" {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-observer-missing-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.write_binary(root + "/preserved", b"original bytes")
  let modes = [("sticky", 0o1755, "1755"), ("setuid", 0o4777, "4777")]
  for (name, permission, _) in modes {
    @fs.mkdir(root + "/" + name)
    @fs.chmod(root + "/" + name, permission)
  }
  let entries = snapshot(root, observe=["mode"], content=false)
  for (name, _, expected) in modes {
    let matches = entries.filter(entry => entry.path == name)
    assert_eq(matches.length(), 1)
    assert_eq(matches[0].metadata["mode"], expected)
  }
  try snapshot(root, observe=["mode"], stat_path=root + "/missing-stat") catch {
    error =>
      assert_true(
        error.to_string().contains("required observation unavailable: mode"),
      )
  } noraise {
    _ => fail("unavailable metadata must not produce a successful snapshot")
  }
  assert_eq(@fs.read_binary(root + "/preserved"), b"original bytes")
}

///|
async test "snapshot failure after success retains streams and infrastructure classification" {
  if host_platform() == "windows" {
    return
  }
  require_lifecycle_observers(["/bin/rm"])
  let root = @fs.tmpdir(prefix="mooncmd-snapshot-failure-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  // This host observer destroys its own fixture to exercise the harness's
  // snapshot failure path; it is not a command package implementation.
  let fixture : Case = @json.from_json({
    "id": "snapshot-failure",
    "command": "remove-fixture",
    "args": ["-rf", "${WORK}"],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "comparison": "contract",
    "expected_stdout_text": "",
    "expected_stderr_text": "",
    "normalizations": [],
  })
  let report = execute_contract(
    fixture,
    root,
    root + "/reports",
    retain_success=true,
    observer="/bin/rm",
  )
  assert_eq(report.result, "infra", msg=report.detail)
  assert_eq(report.stage, "snapshot")
  assert_eq(report.observations, [])
  guard report.evidence is Some(evidence) else {
    fail("snapshot failure must retain evidence")
  }
  assert_eq(@fs.read_text(evidence + "/status.txt"), "0")
  assert_eq(@fs.read_binary(evidence + "/stdout.bin"), b"")
  assert_eq(@fs.read_binary(evidence + "/stderr.bin"), b"")
}

///|
async test "deadline returns only after the direct child is reaped" {
  if host_platform() == "windows" {
    return
  }
  require_lifecycle_observers(["/bin/sh", "/bin/kill"])
  // The fixed host observer prints its PID and then becomes the same direct
  // child through exec. Signal zero also detects unreaped POSIX zombies.
  let timings : Map[String, Int64] = Map([])
  let result = run_with_deadline(
    "/bin/sh",
    [
      "-c", "printf '%s\n' \"$$\"; printf partial >&2; exec 1>&- 2>&-; exec sleep 30",
    ],
    500,
    timings~,
  )
  assert_true(result.timed_out)
  for stream in ["stdout", "stderr"] {
    assert_true(timings["spawned"] <= timings[stream + "_first"])
    assert_true(timings[stream + "_first"] <= timings[stream + "_eof"])
  }
  assert_false(timings.contains("exited"))
  assert_eq(result.output.stderr, b"partial")
  assert_eq(result.cleanup_error, None)
  assert_true(result.output.status != -1)
  let pid = @utf8.decode(result.output.stdout).trim().to_owned()
  assert_true(@string.parse_int(pid) > 1)
  let observed = run("/bin/kill", ["-0", pid])
  assert_true(
    observed.status != 0,
    msg="direct child still exists after deadline cleanup",
  )
}

///|
async test "cleanup permission failure retains candidate evidence" {
  if host_platform() == "windows" {
    return
  }
  require_lifecycle_observers(["/bin/chmod", "/usr/bin/id"])
  let identity = run("/usr/bin/id", ["-u"])
  require_lifecycle_unprivileged_user(identity)
  let root = @fs.tmpdir(prefix="mooncmd-cleanup-failure-")
  let evidence = root + "/reports/cleanup-failure"
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  // Restore access even when the regression fails, so a test fault cannot
  // leave deliberately protected directories in the caller's temp root.
  defer @async.protect_from_cancel(() => {
    ignore(run("/bin/chmod", ["700", evidence])) catch {
      _ => ()
    }
  })
  let fixture : Case = @json.from_json({
    "id": "cleanup-failure",
    "command": "protect-evidence",
    "args": ["500", "${WORK}/.."],
    "files": [],
    "environment": {},
    "expected_status": 0,
    "comparison": "contract",
    "expected_stdout_text": "",
    "expected_stderr_text": "",
    "normalizations": [],
  })
  let report = execute_contract(
    fixture,
    root,
    root + "/reports",
    observer="/bin/chmod",
  )
  assert_eq(report.result, "infra", msg=report.detail)
  assert_eq(report.stage, "cleanup")
  assert_eq(report.evidence, Some(evidence + ".cleanup-evidence"))
  assert_true(@fs.exists(evidence + "/work"))
  assert_eq(report.observations, [])
  assert_eq(@fs.read_text(evidence + ".cleanup-evidence/status.txt"), "0")
  assert_eq(@fs.read_binary(evidence + ".cleanup-evidence/stdout.bin"), b"")
  assert_eq(@fs.read_binary(evidence + ".cleanup-evidence/stderr.bin"), b"")
  assert_eq(
    @fs.read_text(evidence + ".cleanup-evidence/fixture-path.txt"),
    evidence + "\n",
  )
}

///|
fn lifecycle_listener_owners(result : RunResult) -> Array[Int32] raise {
  let output = @utf8.decode(result.stdout).trim().to_owned()
  guard result.stderr == b"" &&
    (result.status == 0 || (result.status == 1 && output == "")) else {
    fail(
      "listener observer infrastructure failure: status=\{result.status}, stderr=\{@utf8.decode(result.stderr)}",
    )
  }
  if output == "" {
    guard result.status == 1 else {
      fail(
        "listener observer infrastructure failure: empty successful lsof output",
      )
    }
    return []
  }
  let owners : Array[Int32] = []
  for line in output.split("\n") {
    let pid = line.trim().to_owned()
    guard pid != "" && pid.iter().all(char => char is ('0'..<='9')) else {
      fail("listener observer infrastructure failure: invalid owner PID")
    }
    let pid = @string.parse_int(pid) catch {
      _ => fail("listener observer infrastructure failure: invalid owner PID")
    }
    guard pid > 0 else {
      fail("listener observer infrastructure failure: nonpositive owner PID")
    }
    owners.push(pid)
  }
  owners
}

///|
fn lifecycle_windows_listener_present(
  result : RunResult,
  port : Int32,
) -> Bool raise {
  guard result.status == 0 && result.stderr == b"" else {
    fail("listener observer infrastructure failure: Windows query failed")
  }
  if result.stdout == b"" {
    return false
  }
  let endpoint = "127.0.0.1:\{port}"
  let lines = @utf8.decode(result.stdout)
    .split("\n")
    .map(line => line.to_owned())
    .collect()
  guard lines.last() == Some("") else {
    fail("listener observer infrastructure failure: incomplete endpoint output")
  }
  for index = 0; index + 1 < lines.length(); index = index + 1 {
    guard lines[index] == endpoint || lines[index] == endpoint + "\r" else {
      fail(
        "listener observer infrastructure failure: unexpected endpoint output",
      )
    }
  }
  true
}

///|
fn lifecycle_listener_observation(
  observed : TimedRun,
  windows : Bool,
  port : Int32,
  phase : String,
  elapsed_ms : Int64,
) -> Bool raise {
  let diagnostic : Json = {
    "phase": Json(phase),
    "port": Json(port),
    "budget_ms": 15000,
    "elapsed_ms": Json(elapsed_ms),
    "timed_out": Json(observed.timed_out),
    "cleanup_error": match observed.cleanup_error {
      Some(error) => Json(error)
      None => null
    },
    "status": Json(observed.output.status),
    "stdout": Json(@utf8.decode_lossy(observed.output.stdout)),
    "stderr": Json(@utf8.decode_lossy(observed.output.stderr)),
    "stdout_hex": Json(@crypto.bytes_to_hex_string(observed.output.stdout)),
    "stderr_hex": Json(@crypto.bytes_to_hex_string(observed.output.stderr)),
  }
  guard !observed.timed_out && observed.cleanup_error is None else {
    fail(
      "listener observer infrastructure incomplete: " +
      canonical_json(diagnostic),
    )
  }
  try {
    if windows {
      lifecycle_windows_listener_present(observed.output, port)
    } else {
      !lifecycle_listener_owners(observed.output).is_empty()
    }
  } catch {
    error =>
      fail(
        "listener observer infrastructure failure: \{error}; diagnostic: " +
        canonical_json(diagnostic),
      )
  }
}

///|
async fn observe_lifecycle_listener(port : Int32, phase : String) -> Bool {
  let windows = host_platform() == "windows"
  let program = if windows {
    "powershell.exe"
  } else if host_platform() == "macos" {
    "/usr/sbin/lsof"
  } else {
    "/usr/bin/lsof"
  }
  let args = if windows {
    [
      "-NoLogo",
      "-NoProfile",
      "-NonInteractive",
      "-Command",
      "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object { $_.Address.Equals([System.Net.IPAddress]::Loopback) -and $_.Port -eq \{port} } | ForEach-Object { $_.ToString() }",
    ]
  } else {
    ["-nP", "-a", "-iTCP@127.0.0.1:\{port}", "-sTCP:LISTEN", "-t"]
  }
  let start = @async.now()
  let observed = run_with_deadline(program, args, 15000) catch {
    error =>
      fail(
        "listener observer infrastructure unavailable: phase=\{phase}, port=\{port}, budget_ms=15000, elapsed_ms=\{@async.now() - start}, error=\{error}",
      )
  }
  lifecycle_listener_observation(
    observed,
    windows,
    port,
    phase,
    @async.now() - start,
  )
}

///|
test "listener observation rejects unavailable and malformed diagnostics" {
  assert_eq(
    lifecycle_listener_owners({ status: 0, stdout: b"123\n", stderr: b"", }),
    [123],
  )
  assert_eq(
    lifecycle_listener_owners({ status: 1, stdout: b"", stderr: b"", }),
    [],
  )
  for
    result in [
      { status: 0, stdout: b"", stderr: b"", },
      { status: 1, stdout: b"123\n", stderr: b"", },
      { status: 0, stdout: b"warning\n", stderr: b"", },
      { status: 0, stdout: b"0\n", stderr: b"", },
      { status: 0, stdout: b"123\n", stderr: b"unavailable", },
      { status: 0, stdout: b"p123\nf32\n", stderr: b"", },
    ] {
    try ignore(lifecycle_listener_owners(result)) catch {
      error => assert_true(error.to_string().contains("infrastructure"))
    } noraise {
      _ => fail("invalid listener diagnostics must not prove closure")
    }
  }
  for
    (stdout, expected) in [
      (b"", false),
      (b"127.0.0.1:43210\n", true),
      (b"127.0.0.1:43210\r\n", true),
    ] {
    assert_eq(
      lifecycle_listener_observation(
        {
          output: { status: 0, stdout, stderr: b"", },
          timed_out: false,
          cleanup_error: None,
        },
        true,
        43210,
        "before-request",
        2L,
      ),
      expected,
    )
  }
  let success : RunResult = {
    status: 0,
    stdout: b"127.0.0.1:43210\r\n",
    stderr: b"",
  }
  for
    (output, timed_out, cleanup_error) in [
      ({ status: 1, stdout: b"", stderr: b"", }, false, None),
      ({ ..success, stderr: b"unavailable", }, false, None),
      ({ ..success, stdout: b"123\r\n", }, false, None),
      ({ ..success, stdout: b"127.0.0.1:43211\r\n", }, false, None),
      ({ ..success, stdout: b"0.0.0.0:43210\r\n", }, false, None),
      ({ ..success, stdout: b"127.0.0.1:43210", }, false, None),
      ({ ..success, stdout: b"127.0.0.1:43210\r\n\r\n", }, false, None),
      ({ ..success, stdout: b"\n", }, false, None),
      ({ ..success, stdout: b"\xff", }, false, None),
      (success, true, None),
      (success, false, Some("synthetic child wait failure")),
    ] {
    try
      ignore(
        lifecycle_listener_observation(
          { output, timed_out, cleanup_error, },
          true,
          43210,
          "after-joined-cleanup",
          15001L,
        ),
      )
    catch {
      error => {
        let detail = error.to_string()
        for
          expected in [
            "infrastructure", "after-joined-cleanup", "43210", "budget_ms", "15000",
            "elapsed_ms", "15001", "timed_out", "cleanup_error", "status", "stdout_hex",
            "stderr_hex",
          ] {
          assert_true(detail.contains(expected))
        }
        if timed_out {
          assert_true(detail.contains("\"timed_out\":true"))
        }
        if cleanup_error is Some(reason) {
          assert_true(detail.contains(reason))
        }
      }
    } noraise {
      _ => fail("invalid listener diagnostics must not prove closure")
    }
  }
}

///|
async test "HTTP fixture serves requests and releases its listening port" {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
    error => fail("HTTP lifecycle fixture could not start: \{error}")
  }
  // This fallback runs after the closure assertion; successful cleanup must
  // come from the owning group after its connection handlers have joined.
  defer server.close()
  // Establish that this observer sees the fixture's actual LISTEN endpoint.
  // Missing tools or malformed observations are failed prerequisites.
  assert_true(
    observe_lifecycle_listener(
      server.local_addr().port.to_int(),
      "before-request",
    ),
    msg="listener observer infrastructure cannot see the active fixture",
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group <| group => {
      // Match the owner-scoped cleanup used by the network, compatibility
      // and policy scenarios. A child-local defer alone is not this contract.
      group.add_defer(() => server.close())
      group.spawn_bg(no_wait=true, () => run_http_fixture(server))
      let (response, body) = @http.get(
        "http://127.0.0.1:\{server.local_addr().port}/fixed",
      )
      assert_eq(response.code, 200)
      assert_eq(body.binary(), b"hello")
    }
  })
  // Inspect LISTEN endpoints directly. A client connection to a recently
  // freed ephemeral port can self-connect; TIME_WAIT also is not a listener.
  assert_false(
    observe_lifecycle_listener(
      server.local_addr().port.to_int(),
      "after-joined-cleanup",
    ),
    msg="HTTP fixture retains a LISTEN endpoint after joined task cleanup",
  )
}

///|
async test "HTTPS fixture rejects untrusted TLS and releases its subprocess port" {
  // The registry excludes Windows until its OpenSSL observer is provisioned
  // and this subprocess/TLS lifecycle has been validated there.
  if host_platform() == "windows" {
    return
  }
  let root = @fs.tmpdir(prefix="mooncmd-https-lifecycle-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let mut workspace = @fs.realpath(".")
  while !@fs.exists(workspace + "/moon.work") {
    let parent = @path.Path(workspace).dirname().to_string()
    guard parent != workspace else { fail("workspace fixture root not found") }
    workspace = parent
  }
  let port = Ref(0)
  @async.with_task_group <| group => {
    let (child, url) = spawn_https_fixture_process(
      group,
      root,
      fixture_directory=workspace + "/tests/fixtures/http",
    )
    group.add_defer(() => {
      child.cancel()
      @async.protect_from_cancel(() => ignore(child.wait()))
    })
    port.val = @string.parse_int(
      url.strip_prefix("https://127.0.0.1:").unwrap().to_owned(),
    )
    @async.with_timeout(5000, () => {
      // Prove that the fixture can complete TLS and serve its expected bytes
      // before attributing the next request's failure to certificate trust.
      let client = @http.ClientConnection(url, trust=@tls.NoVerification)
      defer client.close()
      client.request(Get, "/fixed.txt")
      let response = client.end_request()
      assert_eq(response.code, 200)
      assert_eq(client.read_all(), b"hello\n")
      client.close()
      try @http.get(url + "/fixed.txt") catch {
        @tls.TlsError::_ => ()
        error => fail("expected TLS verification failure, observed \{error}")
      } noraise {
        _ => fail("self-signed fixture must not pass system-root verification")
      }
    })
  }
  let replacement = @socket.TcpServer(
    @socket.Addr::parse("127.0.0.1:\{port.val}"),
    reuse_addr=true,
  )
  replacement.close()
}
