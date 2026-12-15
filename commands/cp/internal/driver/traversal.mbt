///|
priv enum LinkTraversal {
  NeverFollowLinks
  FollowCommandLineLinks
  FollowAllLinks
}

///|
priv enum Phase {
  Check
  Copy
}

///|
fn CpOptions::require_creation_mode(
  self : CpOptions,
) -> Unit raise @fsops.FsOpError {
  if self.preserve_permissions && !@platform.permission_reads_supported() {
    let message = if self.remove_destination {
      "--remove-destination requires --no-preserve=mode"
    } else {
      "preserving source permissions requires a public mode reader; use --no-preserve=mode for a new destination"
    }
    raise @fsops.FsOpError(message)
  }
}

///|
async fn source_kind(
  source : String,
  traversal : LinkTraversal,
  command_line : Bool,
) -> @fs.FileKind {
  let follow = traversal is FollowAllLinks ||
    (command_line && traversal is FollowCommandLineLinks)
  let kind = @fs.kind(source, follow_symlink=follow) catch {
    err =>
      raise CopyDiagnostic(
        "cannot stat \{@quoting.shell_name(source, force=true)}: \{@pathresolve.error_text(err)}",
      )
  }
  if command_line &&
    kind != Directory &&
    @fsops.strip_source_slashes(source) != source {
    raise CopyDiagnostic(
      "cannot stat \{@quoting.shell_name(source, force=true)}: Not a directory",
    )
  }
  kind
}

///|
/// Check and copy walk the same entries. Repeat mutable filesystem checks
/// during the write pass and keep only the active directory stack.
async fn copy_directory(
  source : String,
  target : String,
  options : CpOptions,
  phase : Phase,
  ancestors : Array[String],
  parent_device : UInt64?,
) -> Bool {
  let real = @fs.realpath(source)
  if ancestors.contains(real) {
    raise @fsops.FsOpError("symbolic-link directory cycle at '\{source}'")
  }
  let kind = @fsops.kind_if_exists(target)
  let follow_target = kind == Some(SymLink) && options.keep_directory_symlink
  if follow_target {
    if @fs.kind(target) != Directory {
      raise @fsops.FsOpError("destination is not a directory: '\{target}'")
    }
  } else if kind is Some(existing) && existing != Directory {
    raise CopyDiagnostic(
      "cannot overwrite non-directory \{@quoting.shell_name(target, force=true)} with directory \{@quoting.shell_name(source, force=true)}",
    )
  }
  if ancestors.is_empty() ||
    follow_target ||
    options.traversal is FollowAllLinks {
    let resolved = @pathresolve.resolve_path(target, Missing, false)
    if @pathresolve.inside(resolved, real) ||
      (
        follow_target &&
        !ancestors.is_empty() &&
        @pathresolve.inside(resolved, ancestors[0])
      ) {
      raise @fsops.FsOpError("directory destination is inside the source")
    }
  }
  if ancestors.is_empty() {
    options.require_creation_mode()
  }
  let device = if options.mounts is Some(mounts) {
    guard @async.platform is Linux else {
      raise @fsops.FsOpError(
        "recursive --one-file-system requires Linux procfs",
      )
    }
    let numbers = @mountinfo.numbers(source, Directory)
    Some(mounts.lookup(numbers.mount_id).device())
  } else {
    None
  }
  let mut changed = kind is None
  if changed && phase is Copy {
    @fs.mkdir(target, permission=0o777)
    options.report.transfer(source, target)
  }
  // cp -x creates the directory at a mount boundary, then skips its children.
  if parent_device is Some(_) && device != parent_device {
    return changed
  }
  ancestors.push(real)
  defer ignore(ancestors.pop())
  let entries = @fs.readdir(
    source,
    include_hidden=true,
    include_special=false,
    sort=false,
  )
  entries.sort_by((left, right) => left.lexical_compare(right))
  for entry in entries {
    let src = @fsops.path_in(source, entry)
    let dst = @fsops.path_in(target, entry)
    let current = source_kind(src, options.traversal, false)
    let copied = if current == Directory {
      copy_directory(src, dst, options, phase, ancestors, device)
    } else {
      copy_leaf(src, dst, current, options, phase)
    }
    if copied {
      changed = true
    }
  }
  changed
}

///|
async fn copy_one(
  source : String,
  target : String,
  options : CpOptions,
  parents~ : Array[(String, String)] = [],
) -> Bool {
  let kind = source_kind(source, options.traversal, true)
  if kind == Directory && !options.recursive {
    raise CopyDiagnostic(
      "-r not specified; omitting directory \{@quoting.shell_name(source, force=true)}",
    )
  }
  if kind == Directory {
    ignore(copy_directory(source, target, options, Check, [], None))
  } else if !parents.is_empty() {
    options.require_creation_mode()
    ignore(copy_leaf(source, target, kind, options, Check))
  }
  for pair in parents {
    let (src, dst) = pair
    @fs.mkdir(dst, permission=0o777)
    if !(options.report is Quiet) {
      @stdio.stdout.write("\{src} -> \{dst}\n")
    }
  }
  if kind == Directory {
    copy_directory(source, target, options, Copy, [], None)
  } else {
    copy_leaf(source, target, kind, options, Copy)
  }
}
