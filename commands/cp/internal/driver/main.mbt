///|
priv struct CpOptions {
  remove_destination : Bool
  recursive : Bool
  no_clobber : Bool
  no_target_directory : Bool
  verbose : Bool
  traversal : LinkTraversal
  update : @fsops.UpdateMode
  preserve_permissions : Bool
}

///|
async fn replacement_decision(
  source : String,
  target : String,
  options : CpOptions,
) -> @fsops.OverwriteDecision {
  guard @fsops.kind_if_exists(target) is Some(target_kind) else {
    return ReplaceDestination
  }
  if options.no_clobber {
    return SkipDestination
  }
  if target_kind == Directory {
    return ReplaceDestination
  }
  let source_time = @fsops.read_file_timestamp(source, ModificationTime)
  let destination_time = @fsops.read_file_timestamp(
    target,
    ModificationTime,
    follow_symlink=false,
  )
  @fsops.overwrite_decision(options.update, source_time, Some(destination_time))
}

///|
async fn copy_one(
  source : String,
  target : String,
  options : CpOptions,
) -> Bool {
  // A no-op selected by the command does not require copy capabilities.
  let kind = @fs.kind(source) catch {
    @os_error.OSError(_) as err if options.remove_destination && err.is_ENOENT() =>
      raise CopyDiagnostic("cannot stat '\{source}': No such file or directory")
    @os_error.OSError(_) as err if err.is_ENOTDIR() =>
      raise CopyDiagnostic("cannot stat '\{source}': Not a directory")
    error => raise error
  }
  if kind != Directory && @fsops.strip_source_slashes(source) != source {
    raise CopyDiagnostic("cannot stat '\{source}': Not a directory")
  }
  if kind == Regular {
    match replacement_decision(source, target, options) {
      SkipDestination => return false
      RejectDestination =>
        raise @fsops.FsOpError("destination exists under update=none-fail")
      ReplaceDestination => ()
    }
  }
  if options.remove_destination {
    guard !options.preserve_permissions else {
      raise @fsops.FsOpError("--remove-destination requires --no-preserve=mode")
    }
    return copy_removing_destination(
      source,
      target,
      options.traversal,
      verbose=options.verbose,
    )
  }
  copy_path_with_links(
    source,
    target,
    options.recursive,
    false,
    options.traversal,
    preserve_permissions=options.preserve_permissions,
  )
}

///|
pub async fn run_main() -> Unit {
  let preservation : Preservation = {
    metadata: Set([]),
    source_mode: true,
    require_context: false,
    require_xattr: false,
  }
  let mut context_warnings = 0
  let result = Ok(
    @fsops.parse_transfer_options("cp", @env.args()[1:], option_specs(), observe=(
      name,
      value,
    ) => {
      match name {
        "archive" => preservation.apply("all", preserve=true)
        "preserve" | "preserve-attributes" =>
          preservation.apply(
            value.unwrap_or("mode,ownership,timestamps"),
            preserve=true,
          )
        "no-preserve" => preservation.apply(value.unwrap(), preserve=false)
        "context" if value is Some(_) => context_warnings += 1
        _ => ()
      }
    }),
  ) catch {
    @fsops.FsOpError(message) => Err(message)
  }
  for _ in 0..<context_warnings {
    @stdio.stderr.write(
      "cp: warning: ignoring --context; it requires an SELinux-enabled kernel\n",
    )
  }
  let (parsed, update) = match result {
    Ok(options) => options
    Err(message) => {
      @stdio.stderr.write("cp: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.write("cp \{MODULE_VERSION}\n")
    return
  }
  let no_clobber = parsed.last_occurrence(["interactive", "no-clobber"]) ==
    Some("no-clobber")
  let backup = @fsops.transfer_backup("cp", parsed, update, no_clobber~) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("cp: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  if preservation.require_context || preservation.require_xattr {
    @stdio.stderr.write(
      if preservation.require_context {
        "cp: cannot preserve security context without an SELinux-enabled kernel\n"
      } else {
        "cp: cannot preserve extended attributes, cp is built without xattr support\n"
      },
    )
    @env.exit(1)
    return
  }
  let (sources, destination) = @fsops.transfer_operands(
    "cp",
    parsed.operands,
    parsed.values("target-directory"),
    no_target_directory=parsed.contains("no-target-directory"),
  ) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.write("cp: \{message}\n")
      @env.exit(1)
      return
    }
  }
  if !preservation.metadata.is_empty() {
    @stdio.stderr.write(
      "cp: metadata and symbolic-link preservation are unavailable in the portable filesystem profile\n",
    )
    @env.exit(1)
    return
  }
  let remove_destination = parsed.contains("remove-destination")
  let recursive = parsed.contains("recursive") || parsed.contains("archive")
  if remove_destination &&
    (
      sources.length() != 1 ||
      recursive ||
      parsed.contains("interactive") ||
      backup != NoBackup
    ) {
    @stdio.stderr.write(
      "cp: --remove-destination supports one nonrecursive source without interaction or backups\n",
    )
    @env.exit(1)
    return
  }
  let traversal = match
    parsed.last_occurrence([
      "dereference-command-line", "dereference", "no-dereference", "archive",
    ]) {
    Some("dereference-command-line") => LinkTraversal::FollowCommandLineLinks
    Some("dereference") => LinkTraversal::FollowAllLinks
    Some("no-dereference") | Some("archive") => LinkTraversal::NeverFollowLinks
    _ => if recursive { NeverFollowLinks } else { FollowCommandLineLinks }
  }
  let options : CpOptions = {
    remove_destination,
    recursive,
    no_clobber,
    no_target_directory: parsed.contains("no-target-directory"),
    verbose: parsed.contains("verbose"),
    traversal,
    update,
    preserve_permissions: preservation.source_mode,
  }
  let destination_kind : @fs.FileKind? = if parsed.contains("target-directory") {
    Some(Directory)
  } else {
    try {
      let kind = @fsops.kind_if_exists(destination)
      if !options.no_target_directory && kind is Some(SymLink) {
        Some(@fs.kind(destination)) catch {
          @os_error.OSError(_) as err if err.is_ENOENT() => kind
          error => raise error
        }
      } else {
        kind
      }
    } catch {
      err => {
        @stdio.stderr.write("cp: cannot inspect '\{destination}': \{err}\n")
        @env.exit(1)
        return
      }
    }
  }
  if sources.length() > 1 && destination_kind != Some(Directory) {
    @stdio.stderr.write(
      "cp: destination is not a directory: '\{destination}'\n",
    )
    @env.exit(1)
    return
  }
  let mut failed = false
  let into_directory = !options.no_target_directory &&
    destination_kind == Some(Directory)
  let strip = into_directory && parsed.contains("strip-trailing-slashes")
  for operand in sources {
    let source = if strip {
      @fsops.strip_source_slashes(operand)
    } else {
      operand
    }
    let target = if into_directory {
      @fsops.destination_in(destination, source)
    } else {
      destination
    }
    let copied = copy_one(source, target, options) catch {
      CopyDiagnostic(message) => {
        @stdio.stderr.write("cp: \{message}\n")
        failed = true
        false
      }
      err => {
        let message = match err {
          @fsops.FsOpError(message) => message
          _ => err.to_string()
        }
        @stdio.stderr.write(
          "cp: cannot copy '\{source}' to '\{target}': \{message}\n",
        )
        failed = true
        false
      }
    }
    if copied && options.verbose && !options.remove_destination {
      @stdio.stdout.write("'\{source}' -> '\{target}'\n")
    }
  }
  if failed {
    @env.exit(1)
  }
}
