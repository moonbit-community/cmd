///|
priv enum When {
  Auto
  Always
  Never
}

///|
fn When::parse(option : String, raw : String) -> When raise @args.CliError {
  let choices = if option == "--sparse" {
    [["never"], ["auto"], ["always"]]
  } else {
    [["auto"], ["always"], ["never"]]
  }
  match @args.gnu_choice(option, raw, choices) {
    "auto" => Auto
    "always" => Always
    _ => Never
  }
}

///|
priv enum Operation {
  Contents(sparse~ : When, reflink~ : When)
  Attributes
  Symbolic(force~ : Bool)
}

///|
priv enum Report {
  Quiet
  Verbose
  Debug
}

///|
priv struct CpOptions {
  operation : Operation
  remove_destination : Bool
  recursive : Bool
  copy_contents : Bool
  keep_directory_symlink : Bool
  mounts : @mountinfo.Table?
  report : Report
  traversal : LinkTraversal
  update : @fsops.UpdateMode
  preserve_permissions : Bool
}

///|
pub async fn run_main() -> Unit {
  let preservation : Preservation = {
    metadata: Set([]),
    source_mode: true,
    require_context: false,
    require_xattr: false,
  }
  let mut sparse : When = Auto
  let mut reflink : When = Auto
  let mut context_warnings = 0
  let result = Ok(
    @fsops.parse_transfer_options("cp", @env.args()[1:], option_specs(), observe=(
      name,
      value,
    ) => {
      match name {
        "sparse" => sparse = When::parse("--sparse", value.unwrap())
        "reflink" =>
          reflink = When::parse("--reflink", value.unwrap_or("always"))
        "archive" => preservation.apply("all", preserve=true)
        "preserve-links" => preservation.apply("links", preserve=true)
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
    @stdio.stderr.text.write(
      "cp: warning: ignoring --context; it requires an SELinux-enabled kernel\n",
    )
  }
  let (parsed, update) = match result {
    Ok(options) => options
    Err(message) => {
      @stdio.stderr.text.write("cp: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("cp \{MODULE_VERSION}\n")
    return
  }
  let no_clobber = parsed.last_occurrence(["interactive", "no-clobber"]) ==
    Some("no-clobber")
  let backup = @fsops.transfer_backup("cp", parsed, update, no_clobber~) catch {
    @fsops.FsOpError(message) => {
      @stdio.stderr.text.write("cp: " + message + "\n")
      @env.exit(1)
      return
    }
  }
  if reflink is Always && !(sparse is Auto) {
    @stdio.stderr.text.write(
      "cp: --reflink can be used only with --sparse=auto\nTry 'cp --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  if preservation.require_context || preservation.require_xattr {
    @stdio.stderr.text.write(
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
      @stdio.stderr.text.write("cp: \{message}\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("link") {
    @stdio.stderr.text.write(
      if parsed.contains("symbolic-link") {
        "cp: cannot make both hard and symbolic links\nTry 'cp --help' for more information.\n"
      } else {
        "cp: hard links are unavailable in the portable filesystem API\n"
      },
    )
    @env.exit(1)
    return
  }
  if !preservation.metadata.is_empty() {
    @stdio.stderr.text.write(
      "cp: metadata and symbolic-link preservation are unavailable in the portable filesystem profile\n",
    )
    @env.exit(1)
    return
  }
  if (parsed.contains("symbolic-link") || parsed.contains("attributes-only")) &&
    (backup != NoBackup || (parsed.contains("interactive") && !no_clobber)) {
    @stdio.stderr.text.write(
      "cp: symbolic links and attributes-only copies do not support interaction or backups\n",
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
    @stdio.stderr.text.write(
      "cp: --remove-destination supports one nonrecursive source without interaction or backups\n",
    )
    @env.exit(1)
    return
  }
  let traversal = match
    parsed.last_occurrence([
      "dereference-command-line", "dereference", "no-dereference", "archive", "preserve-links",
    ]) {
    Some("dereference-command-line") => LinkTraversal::FollowCommandLineLinks
    Some("dereference") => LinkTraversal::FollowAllLinks
    Some("no-dereference" | "archive" | "preserve-links") =>
      LinkTraversal::NeverFollowLinks
    _ => if recursive { NeverFollowLinks } else { FollowCommandLineLinks }
  }
  let operation : Operation = if parsed.contains("symbolic-link") {
    Symbolic(force=parsed.contains("force"))
  } else if parsed.contains("attributes-only") {
    Attributes
  } else {
    Contents(sparse~, reflink=if sparse is Never { Never } else { reflink })
  }
  let report : Report = if parsed.contains("debug") {
    Debug
  } else if parsed.contains("verbose") {
    Verbose
  } else {
    Quiet
  }
  let copy_contents = parsed.contains("copy-contents")
  let options : CpOptions = {
    operation,
    remove_destination,
    recursive,
    copy_contents,
    keep_directory_symlink: copy_contents &&
    parsed.contains("keep-directory-symlink") &&
    !(operation is Symbolic(..)),
    mounts: if parsed.contains("one-file-system") {
      Some(@mountinfo.Table::new())
    } else {
      None
    },
    report,
    traversal,
    update: if no_clobber {
      UpdateNone
    } else {
      update
    },
    preserve_permissions: preservation.source_mode,
  }
  let no_target_directory = parsed.contains("no-target-directory")
  let destination_kind : @fs.FileKind? = if sources.length() > 1 ||
    parsed.contains("target-directory") {
    Some(Directory)
  } else {
    @fsops.transfer_destination_kind(
      destination,
      follow_directory_link=!no_target_directory,
    ) catch {
      @os_error.OsError(NotDirectory, ..) => None
      error => {
        @stdio.stderr.text.write(
          "cp: cannot stat " +
          @quoting.shell_name(destination, force=true) +
          ": " +
          @pathresolve.error_text(error) +
          "\n",
        )
        @env.exit(1)
        return
      }
    }
  }
  let mut failed = false
  let into_directory = !no_target_directory &&
    destination_kind == Some(Directory)
  let parents = parsed.contains("parents")
  if parents && !into_directory {
    @stdio.stderr.text.write(
      "cp: with --parents, the destination must be a directory\nTry 'cp --help' for more information.\n",
    )
    @env.exit(1)
    return
  }
  let strip = into_directory && parsed.contains("strip-trailing-slashes")
  for operand in sources {
    let source = if strip {
      @fsops.strip_source_slashes(operand)
    } else {
      operand
    }
    let target = if parents {
      parent_target(destination, source)
    } else if into_directory {
      @fsops.destination_in(destination, source)
    } else {
      destination
    }
    try {
      let missing = if parents {
        missing_parents(destination, source)
      } else {
        []
      }
      copy_one(source, target, options, parents=missing)
    } catch {
      CopyDiagnostic(message) => {
        @stdio.stderr.text.write("cp: \{message}\n")
        failed = true
      }
      err => {
        let message = match err {
          @fsops.FsOpError(message) => message
          _ => err.to_string()
        }
        @stdio.stderr.text.write(
          "cp: cannot copy '\{source}' to '\{target}': \{message}\n",
        )
        failed = true
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
