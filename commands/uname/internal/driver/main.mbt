///|
async fn machine() -> String {
  guard @async.platform is Linux else {
    raise Failure("machine type requires Linux procfs")
  }
  // Use the host executable's ELF machine field, never the Wasm target.
  let file = @fs.open("/proc/self/exe", mode=ReadOnly)
  defer file.close()
  let header = file.read_exactly(20)
  guard header.has_prefix(b"\x7fELF") && header[5] == 1 else {
    raise Failure("unsupported host executable format")
  }
  match (header[18], header[19]) {
    (62, 0) => "x86_64"
    (183, 0) => "aarch64"
    (243, 0) if header[4] == 2 => "riscv64"
    _ => raise Failure("unknown host architecture")
  }
}

///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("uname \{MODULE_VERSION}\n")
    return
  }
  guard parsed.operands.is_empty() else {
    raise Failure::Failure("unexpected operand: " + parsed.operands[0])
  }
  let fields : Array[String] = []
  if @async.platform is Windows {
    raise Failure::Failure("kernel name is unavailable on Windows")
  }
  let all = parsed.contains("all")
  for
    (opt, field) in [
      ("kernel-name", @procfs.System),
      ("nodename", Node),
      ("kernel-release", Release),
      ("kernel-version", Version),
    ] {
    if all ||
      parsed.contains(opt) ||
      (parsed.order.is_empty() && opt == "kernel-name") {
      fields.push(
        if @async.platform is MacOS && opt == "kernel-name" {
          "Darwin"
        } else {
          @procfs.kernel_field(field)
        },
      )
    }
  }
  if all || parsed.contains("machine") {
    fields.push(machine())
  }
  if !all {
    for name in ["processor", "hardware-platform"] {
      if parsed.contains(name) {
        fields.push("unknown")
      }
    }
  }
  if all || parsed.contains("operating-system") {
    fields.push(if @async.platform is Linux { "GNU/Linux" } else { "Darwin" })
  }
  @stdio.stdout.text.write(fields.join(" ") + "\n")
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("uname: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("uname: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("uname: \{err}\n")
      @env.exit(1)
    }
  }
}
