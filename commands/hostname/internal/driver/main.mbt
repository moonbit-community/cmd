///|
fn resolve(text : String, name : String, mode : String) -> String raise Failure {
  let target = name.to_lower()
  let addresses : Set[String] = Set([])
  for line in text.split("\n") {
    let words = line
      .before("#")
      .unwrap_or(line)
      .trim()
      .replace_all(old="\t", new=" ")
      .split(" ")
      .filter(x => !x.is_empty())
      .map(StringView::to_owned)
      .collect()
    guard words is [address, primary, .. other] &&
      words[1:].any(x => x.to_lower() == target) else {
      continue
    }
    match mode {
      "ip-address" => addresses.insert(address)
      "alias" => return other.to_owned().join(" ")
      "domain" => return primary.after(".").unwrap_or("").to_owned()
      _ => return primary
    }
  }
  guard !addresses.is_empty() else {
    raise Failure("hostname not found in /etc/hosts")
  }
  addresses.to_array().join(" ")
}

///|
async fn run() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs())
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write(
      if @env.args()[1:] is ["-V"] {
        "hostname 3.23\n"
      } else {
        "hostname \{MODULE_VERSION}\n"
      },
    )
    return
  }
  guard parsed.operands.is_empty() &&
    !parsed.contains("file") &&
    !parsed.contains("boot") else {
    raise Failure::Failure("setting the hostname is unsupported")
  }
  let name = @procfs.kernel_field(Node)
  let mode = parsed.order.last()
  let result = match mode {
    Some("short") => name.split(".").next().unwrap_or("").to_owned()
    Some("all-fqdns" | "all-ip-addresses") =>
      raise Failure("network interface enumeration is unavailable")
    Some("yp") => {
      let domain = @fs.read_text("/proc/sys/kernel/domainname")
        .trim()
        .to_owned()
      guard domain != "" && domain != "(none)" else {
        raise Failure("Local domain name not set")
      }
      domain
    }
    Some(mode) => resolve(@fs.read_text("/etc/hosts"), name, mode)
    None => name
  }
  if mode != Some("domain") || !result.is_empty() {
    @stdio.stdout.text.write(result + "\n")
  }
}

///|
pub async fn run_main() -> Unit {
  run() catch {
    @args.CliError::CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("hostname: \{message}: '\{option}'\n")
      @env.exit(1)
    }
    Failure::Failure(message) => {
      @stdio.stderr.text.write("hostname: \{message}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("hostname: \{err}\n")
      @env.exit(1)
    }
  }
}
