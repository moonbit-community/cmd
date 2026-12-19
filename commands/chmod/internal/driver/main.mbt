///|
priv enum Reporting {
  Normal
  Changes
  Verbose
}

///|
async fn usage_error(message : String) -> Int32 {
  @stdio.stderr.text.write(
    "chmod: " + message + "\nTry 'chmod --help' for more information.\n",
  )
  1
}

///|
async fn run(args : ArrayView[String]) -> Int32 {
  let flags : Set[String] = Set([])
  let mut reference : String? = None
  let mut preserve_root = false
  let mut reporting : Reporting = Normal
  let mut traversal : @permissions.Traversal = Operands
  let mut dereference : @permissions.Dereference = Default
  let operands = @args.scan_gnu_options(
    args,
    option_specs(),
    posix=@env.get_env_var("POSIXLY_CORRECT") is Some(_),
    (name, value) => {
      flags.insert(name)
      match name {
        "reference" => reference = value
        "changes" => reporting = Changes
        "verbose" => reporting = Verbose
        "preserve-root" => preserve_root = true
        "no-preserve-root" => preserve_root = false
        "operand-links" => traversal = Operands
        "logical" => traversal = Logical
        "physical" => traversal = Physical
        "dereference" => dereference = Referent
        "no-dereference" => dereference = LinkItself
        _ => ()
      }
      name == "help" || name == "version"
    },
  ) catch {
    CliError(message~, ..) => return usage_error(message)
  }
  if flags.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  if flags.contains("version") {
    @stdio.stdout.text.write("chmod \{MODULE_VERSION}\n")
    return 0
  }
  let recursive = flags.contains("recursive")
  if recursive && traversal == Physical && dereference == Referent {
    @stdio.stderr.text.write(
      "chmod: -R --dereference requires either -H or -L\n",
    )
    return 1
  }
  guard operands is [first, .. paths] else {
    return usage_error("missing operand")
  }
  if reference is Some(file) {
    (@fs.kind(file) |> ignore) catch {
      error => {
        @stdio.stderr.text.write(
          "chmod: failed to get attributes of \{@quoting.shell_name(file, force=true)}: \{error_message(error)}\n",
        )
        return 1
      }
    }
    @stdio.stderr.text.write(
      "chmod: --reference is unavailable: the portable filesystem API cannot read permission bits\n",
    )
    return 1
  }
  if paths.is_empty() {
    return usage_error("missing operand after " + @quoting.locale_word(first))
  }
  let mode = @mode.parse(first) catch {
    @mode.Invalid =>
      return usage_error("invalid mode: " + @quoting.locale_word(first))
    @mode.ExistingBits => {
      @stdio.stderr.text.write(
        "chmod: invalid mode \{@quoting.locale_word(first)}: result depends on existing permission bits\n",
      )
      return 1
    }
    @mode.OmittedClasses => {
      @stdio.stderr.text.write(
        "chmod: invalid mode \{@quoting.locale_word(first)}: symbolic clauses require explicit classes and an operator\n",
      )
      return 1
    }
  }
  if reporting is Changes {
    @stdio.stderr.text.write(
      "chmod: --changes requires reading the original permission bits\n",
    )
    return 1
  }
  if !@platform.permission_mutation_supported() {
    @stdio.stderr.text.write(
      "chmod: unsupported capability: permission mutation\n",
    )
    return 1
  }
  let guarded_root = if recursive && preserve_root {
    let identity = @xfs.identity("/") catch {
      @xfs.IOError(reason) => {
        @stdio.stderr.text.write(
          "chmod: failed to get attributes of '/': \{reason}\n",
        )
        return 1
      }
    }
    guard identity is Some(_) else {
      @stdio.stderr.text.write("chmod: filesystem root identity unavailable\n")
      return 1
    }
    identity
  } else {
    None
  }
  let options : ChangeOptions = {
    mode,
    traversal,
    dereference,
    recursive,
    guarded_root,
    verbose: reporting is Verbose,
    silent: flags.contains("silent"),
  }
  let mut status = 0
  for path in paths {
    if !options.change(path, operand=true, ancestors=[]) {
      status = 1
    }
  }
  status
}

///|
pub async fn run_main() -> Unit {
  let status = run(@env.args()[1:])
  if status != 0 {
    @env.exit(status)
  }
}
