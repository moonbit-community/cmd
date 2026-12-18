///|
fn resolve(text : String, name : String, mode : String) -> String raise Failure {
  let addresses : Array[String] = []
  let mut canonical = ""
  let mut aliases = ""
  for line in text.split("\n") {
    let words = line
      .split("#")
      .next()
      .unwrap_or("")
      .replace_all(old="\t", new=" ")
      .split(" ")
      .filter(x => !x.is_empty())
      .map(x => x.to_owned())
      .collect()
    guard words is [address, primary, .. other] &&
      words[1:].any(x => x.to_lower() == name.to_lower()) else {
      continue
    }
    if canonical == "" {
      canonical = primary
      aliases = other.to_owned().join(" ")
    }
    if !addresses.contains(address) {
      addresses.push(address)
    }
  }
  guard canonical != "" else {
    raise Failure("hostname not found in /etc/hosts")
  }
  match mode {
    "domain" =>
      match canonical.split_once(".") {
        Some((_, domain)) => domain.to_owned()
        None => ""
      }
    "ip-address" => addresses.join(" ")
    "alias" => aliases
    _ => canonical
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
  let result = match parsed.order.last() {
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
  if parsed.order.last() != Some("domain") || !result.is_empty() {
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
