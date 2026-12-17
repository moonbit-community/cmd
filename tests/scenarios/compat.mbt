///|
async fn cleanup_compat_fixture(root : String) -> Unit nocancel {
  @async.protect_from_cancel(() => @fs.rmdir(root, recursive=true))
}

///|
async fn check_catalog(bin_root : String, failures : Array[String]) -> Unit {
  let catalog = @catalog.commands()
  let names : Set[String] = Set([])
  for contract in catalog {
    if names.contains(contract.name) {
      failures.push("catalog: duplicate command '\{contract.name}'")
    }
    names.insert(contract.name)
    if !@harness.published_mode() {
      let path = @harness.wasm_path(bin_root, contract.name)
      if !@fs.exists(path) {
        failures.push("catalog: missing Wasm artifact '\{path}'")
      }
    }
  }
}

///|
async fn run_environment_boundary_cases(
  bin_root : String,
  failures : Array[String],
) -> Unit {
  let secret_name = "MOOXCLI_COMPAT_SECRET"
  let secret_value = "must-cross-command-process-boundary"
  let injected : Map[String, String] = Map([(secret_name, secret_value)])
  let sh = @harness.run_command(
    bin_root,
    "sh",
    ["-c", "export"],
    extra_env=injected,
  )
  record_result(
    sh.status == 0 && @harness.contains_bytes(sh.stdout, secret_value),
    "sh: parent environment variable did not cross the command shell boundary",
    failures,
  )

  let root = @fs.tmpdir(prefix="mooncmd-environment")
  defer cleanup_compat_fixture(root)
  let makefile = @path.Path(root).join(Path("Makefile")).to_string()
  @fs.write_file(makefile, b"all:\n\t@export\n")
  let make = @harness.run_command(
    bin_root,
    "make",
    ["-s", "-f", makefile],
    extra_env=injected,
  )
  record_result(
    make.status == 0 && @harness.contains_bytes(make.stdout, secret_value),
    "make: parent environment variable did not cross the command recipe boundary",
    failures,
  )

  let printenv = @harness.command_line(bin_root, "printenv", [])
  let xargs = @harness.run_command(
    bin_root,
    "xargs",
    [..printenv, secret_name],
    stdin=b"",
    extra_env=injected,
  )
  record_result(
    xargs.status == 0 && @harness.contains_bytes(xargs.stdout, secret_value),
    "xargs: parent environment variable did not cross the command child boundary",
    failures,
  )

  let env = @harness.run_command(
    bin_root,
    "env",
    [..printenv, secret_name],
    extra_env=injected,
  )
  record_result(
    env.status == 0 && @harness.contains_bytes(env.stdout, secret_value),
    "env: parent environment variable did not cross the command child boundary",
    failures,
  )
}

///|
fn record_result(
  condition : Bool,
  message : String,
  failures : Array[String],
) -> Unit {
  if !condition {
    failures.push(message)
  }
}

///|
async fn expect_round_trip(
  bin_root : String,
  command : String,
  encode_args : Array[String],
  decode_args : Array[String],
  input : Bytes,
  failures : Array[String],
) -> Unit {
  let encoded = @harness.run_command(
    bin_root,
    command,
    encode_args,
    stdin=input,
  )
  if encoded.status != 0 {
    failures.push(
      "\{command}: encoder returned \{encoded.status}: \{encoded.stderr}",
    )
    return
  }
  let decoded = @harness.run_command(
    bin_root,
    command,
    decode_args,
    stdin=encoded.stdout,
  )
  record_result(
    decoded.status == 0 && @harness.bytes_equal(decoded.stdout, input),
    "\{command}: chunk-boundary round trip failed: status=\{decoded.status}, stderr=\{decoded.stderr}",
    failures,
  )
}

///|
async fn run_chunk_boundary_cases(
  bin_root : String,
  failures : Array[String],
) -> Unit {
  for length in [65535, 65536, 65537] {
    let input = patterned_bytes(length)
    expect_round_trip(bin_root, "base64", ["-w0"], ["-d"], input, failures)
    expect_round_trip(bin_root, "xxd", ["-p"], ["-r", "-p"], input, failures)
  }
}
