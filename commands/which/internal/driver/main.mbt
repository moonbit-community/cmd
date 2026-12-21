///|
let command : @argparse.Command = @argparse.Command(
  "which",
  flags=command_flags(),
  positionals=[
    @argparse.PositionArg("operands", num_args=@argparse.ValueRange()),
  ],
  disable_help_flag=true,
  disable_version_flag=true,
  disable_help_subcommand=true,
)

///|
fn path_separator() -> String {
  if @platform.is_windows() {
    ";"
  } else {
    ":"
  }
}

///|
fn has_separator(name : String) -> Bool {
  name.contains("/") ||
  (@platform.is_windows() && (name.contains("\\") || name.contains(":")))
}

///|
async fn executable(path : String) -> Bool {
  (@fs.kind(path) catch { _ => Unknown }) == Regular &&
  (@fs.can_execute(path) catch { _ => false })
}

///|
fn executable_names(name : String) -> Array[String] {
  if !@platform.is_windows() {
    return [name]
  }
  let extensions = @env.get_env_var("PATHEXT")
    .unwrap_or(".COM;.EXE;.BAT;.CMD")
    .split(";")
    .filter(value => value.has_prefix(".") && value.length() > 1)
    .map(value => value.to_owned())
    .collect()
  if extensions.any(extension => {
      name.to_lower().has_suffix(extension.to_lower())
    }) {
    [name]
  } else {
    extensions.map(extension => name + extension)
  }
}

///|
async fn find_executables(name : String, all~ : Bool, silent~ : Bool) -> Bool {
  let names = executable_names(name)
  let direct = has_separator(name)
  let path = if direct { "" } else { @env.get_env_var("PATH").unwrap_or("") }
  let mut found = false
  for directory in path.split(path_separator()) {
    let base = directory.to_owned()
    for filename in names {
      let candidate = if direct {
        filename
      } else if base == "" || base == "." {
        "." + @path.sep.to_string() + filename
      } else {
        @path.Path(base).join(Path(filename)).to_string()
      }
      if !executable(candidate) {
        continue
      }
      if silent {
        return true
      }
      @stdio.stdout.text.write(candidate + "\n")
      if !all {
        return true
      }
      found = true
    }
  }
  found
}

///|
pub async fn run_main() -> Unit {
  let parsed = command.parse(argv=@env.args()[1:], env=Map([])) catch {
    error => {
      let text = error.to_string()
      let line = match text.rev_find("' found") {
        Some(end) => text[:end + 7]
        None => text.split("\n").next().unwrap_or(text[:])
      }
      let diagnostic = match line {
        [.. "error: unexpected argument '--", .. rest] => {
          let spelling = rest.strip_suffix("' found").unwrap_or(rest)
          let name = spelling.split("=").next().unwrap_or(spelling).to_owned()
          if spelling.contains("=") &&
            ["all", "silent", "help", "version"].contains(name) {
            "flag does not accept a value: '\{name}'"
          } else {
            @args.with_help_hint("which", "unknown option: '\{name}'")
          }
        }
        [.. "error: unexpected argument '-", .. rest] => {
          let option = rest.strip_suffix("' found").unwrap_or(rest)
          @args.with_help_hint("which", "unknown short option: '\{option}'")
        }
        _ => text
      }
      @stdio.stderr.text.write("which: \{diagnostic}\n")
      @env.exit(2)
      return
    }
  }
  let operands = parsed.values.get("operands").unwrap_or([])
  if parsed.flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.flags.contains("version") {
    @stdio.stdout.text.write("which \{MODULE_VERSION}\n")
    return
  }
  if operands.is_empty() {
    @stdio.stderr.text.write("which: missing command name\n")
    @env.exit(2)
    return
  }
  let all = parsed.flags.contains("all")
  let silent = parsed.flags.contains("silent")
  let mut missing = false
  for name in operands {
    if !find_executables(name, all~, silent~) {
      missing = true
      if !silent {
        @stdio.stderr.text.write("\{name} not found\n")
      }
    }
  }
  if missing {
    @env.exit(1)
  }
}
