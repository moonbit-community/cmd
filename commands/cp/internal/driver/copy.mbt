///|
priv suberror CopyDiagnostic {
  CopyDiagnostic(String)
}

///|
async fn Report::transfer(
  self : Report,
  source : String,
  target : String,
) -> Unit {
  if !(self is Quiet) {
    @stdio.stdout.write(
      "\{@quoting.shell_name(source, force=true)} -> \{@quoting.shell_name(target, force=true)}\n",
    )
  }
}

///|
async fn should_copy(
  source : String,
  target : String,
  options : CpOptions,
  phase : Phase,
) -> Bool {
  match options.update {
    UpdateAll => return true
    UpdateNone => ()
    UpdateNoneFail =>
      raise CopyDiagnostic(
        "not replacing \{@quoting.shell_name(target, force=true)}",
      )
    UpdateOlder => {
      let from = @fsops.read_file_timestamp(
        source,
        ModificationTime,
        follow_symlink=!(options.traversal is NeverFollowLinks),
      )
      let to = @fsops.read_file_timestamp(
        target,
        ModificationTime,
        follow_symlink=false,
      )
      if @fsops.overwrite_decision(UpdateOlder, from, Some(to))
        is ReplaceDestination {
        return true
      }
    }
  }
  if phase is Copy && options.report is Debug {
    @stdio.stdout.write("skipped \{@quoting.shell_name(target, force=true)}\n")
  }
  false
}

///|
fn same_file(source : String, target : String) -> CopyDiagnostic {
  CopyDiagnostic(
    "\{@quoting.shell_name(source, force=true)} and \{@quoting.shell_name(target, force=true)} are the same file",
  )
}

///|
async fn check_removal(
  source : String,
  destination : String,
  kind : @fs.FileKind,
) -> Unit {
  guard !@platform.is_windows() else {
    raise @fsops.FsOpError(
      "removing existing destination entries requires POSIX file identity",
    )
  }
  match kind {
    Regular => {
      guard @xfs.identity(source, follow_symlink=true) is Some(src_id) &&
        @xfs.identity(destination, follow_symlink=false) is Some(dst_id) else {
        raise @fsops.FsOpError("file identity unavailable")
      }
      if src_id == dst_id &&
        (
          @fs.kind(source, follow_symlink=false) is SymLink ||
          !@fsops.distinct_entries(source, destination)
        ) {
        raise same_file(source, destination)
      }
    }
    SymLink => ()
    _ =>
      raise @fsops.FsOpError(
        "expected a regular destination file or symbolic link",
      )
  }
}

///|
async fn link_source(
  source : String,
  destination : String,
  replace~ : Bool,
) -> Unit {
  let parent = @fsops.dirname(destination)
  if !source.has_prefix("/") &&
    @fsops.kind_if_exists(parent) is Some(_) &&
    @fs.realpath(parent) != @fs.realpath(".") {
    raise CopyDiagnostic(
      "\{@quoting.shell_name(destination)}: can make relative symbolic links only in current directory",
    )
  }
  try {
    if replace {
      // Stage next to the destination so a failed -sf never unlinks old data.
      let temporary = @tempio.Directory::new(prefix=".cp-", parent=Some(parent))
      defer temporary.close()
      let staged = temporary.path() + "/link"
      @fs.symlink(staged, target=source)
      @fs.rename(staged, destination, replace=true)
    } else {
      @fs.symlink(destination, target=source)
    }
  } catch {
    err => {
      let reason = match err {
        @os_error.OSError(_) as e if e.is_EEXIST() => "File exists"
        _ => @pathresolve.error_text(err)
      }
      raise CopyDiagnostic(
        "cannot create symbolic link \{@quoting.shell_name(destination, force=true)} to \{@quoting.shell_name(source, force=true)}: \{reason}",
      )
    }
  }
}

///|
async fn copy_data(
  source : String,
  destination : String,
  options : CpOptions,
  existing~ : Bool,
) -> Unit {
  let input = @fs.open(source, mode=ReadOnly) catch {
    err =>
      raise CopyDiagnostic(
        "cannot open \{@quoting.shell_name(source, force=true)} for reading: \{@pathresolve.error_text(err)}",
      )
  }
  defer input.close()
  let output = @fs.open(
    destination,
    mode=WriteOnly,
    create_mode=if existing { OpenExisting } else { CreateNew },
    permission=0o666,
  ) catch {
    err =>
      raise CopyDiagnostic(
        "cannot create regular file \{@quoting.shell_name(destination, force=true)}: \{@pathresolve.error_text(err)}",
      )
  }
  defer output.close()
  guard options.operation is Contents(sparse~, reflink~) else { return }
  if sparse is Always {
    copy_sparse(input, output)
  } else {
    output.write_reader(input)
  }
  if options.report is Debug {
    let offload = if sparse is Always || reflink is Never {
      "avoided"
    } else {
      "unsupported"
    }
    let clone = if reflink is Never { "no" } else { "unsupported" }
    let holes = if sparse is Always { "zeros" } else { "no" }
    @stdio.stdout.write(
      "copy offload: \{offload}, reflink: \{clone}, sparse detection: \{holes}\n",
    )
  }
}

///|
const SPARSE_BLOCK_BYTES : Int32 = 4096

///|
/// Skip zero blocks with positioned writes. Coalesce adjacent data blocks
/// and extend a trailing hole with a single byte when the input ends.
async fn copy_sparse(input : @fs.File, output : @fs.File) -> Unit {
  let buffer = FixedArray::make(65536, b'\x00')
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  let mut offset = 0L
  let mut written = 0L
  while input.read(buffer, max_len=buffer.length()) is count && count > 0 {
    let mut start = 0
    for i = 0; i < count; i = i + SPARSE_BLOCK_BYTES {
      let end = (i + SPARSE_BLOCK_BYTES).min(count)
      if @bytesearch.count(b'\x00', buffer, i, end) == end - i {
        if start < i {
          output.write_at(bytes[start:i], position=offset + start.to_int64())
          written = offset + i.to_int64()
        }
        start = end
      }
    }
    if start < count {
      output.write_at(bytes[start:count], position=offset + start.to_int64())
      written = offset + count.to_int64()
    }
    offset += count.to_int64()
  }
  if written < offset {
    output.write_at(b"\x00"[:], position=offset - 1L)
  }
}

///|
async fn copy_leaf(
  source : String,
  destination : String,
  kind : @fs.FileKind,
  options : CpOptions,
  phase : Phase,
) -> Bool {
  let follow_target = options.operation is Attributes &&
    !options.remove_destination
  let existing = @fsops.transfer_destination_kind(
    destination,
    follow_directory_link=follow_target,
  ) catch {
    err =>
      raise CopyDiagnostic(
        "cannot stat \{@quoting.shell_name(destination, force=true)}: \{@pathresolve.error_text(err)}",
      )
  }
  if follow_target && existing == Some(SymLink) {
    if phase is Copy {
      options.report.transfer(source, destination)
    }
    raise CopyDiagnostic(
      "not writing through dangling symlink \{@quoting.shell_name(destination, force=true)}",
    )
  }
  if existing is Some(_) && !should_copy(source, destination, options, phase) {
    return false
  }
  if options.operation is Contents(reflink=Always, ..) {
    raise @fsops.FsOpError(
      "--reflink=always requires a filesystem clone operation",
    )
  }
  if options.operation is Symbolic(..) {
    guard @platform.symbolic_link_creation_supported() else {
      raise @fsops.FsOpError("symbolic link creation is unavailable on Windows")
    }
  } else {
    match kind {
      Regular => ()
      SymLink =>
        raise @fsops.FsOpError(
          "symbolic-link sources are not supported: '\{source}'",
        )
      Pipe | BlockDevice | CharDevice if options.copy_contents ||
        !options.recursive => ()
      _ => raise @fsops.FsOpError("unsupported source type: '\{source}'")
    }
    if !(options.operation is Attributes &&
      existing == Some(Regular) &&
      !options.remove_destination) {
      options.require_creation_mode()
    }
  }
  if options.remove_destination && kind != Regular {
    raise @fsops.FsOpError("--remove-destination requires a regular source")
  }
  if existing is Some(target_kind) {
    if options.remove_destination {
      check_removal(source, destination, target_kind)
    } else if target_kind == Directory {
      raise @fsops.FsOpError("destination is a directory: '\{destination}'")
    } else if options.operation is Symbolic(..) ||
      (options.operation is Attributes && target_kind == Regular) {
      if @xfs.identity(source, follow_symlink=kind != SymLink) is Some(id) &&
        @xfs.identity(destination, follow_symlink=follow_target) == Some(id) {
        raise same_file(source, destination)
      }
    } else {
      match target_kind {
        SymLink =>
          raise @fsops.FsOpError(
            "refusing to overwrite symbolic link: '\{destination}'",
          )
        Regular =>
          raise @fsops.FsOpError(
            "overwriting an existing file requires public file identity and handle truncation APIs",
          )
        _ =>
          raise @fsops.FsOpError(
            "unsupported destination type: '\{destination}'",
          )
      }
    }
  }
  if phase is Check {
    return true
  }
  if options.remove_destination && existing is Some(_) {
    @xfs.remove_file(destination)
    if !(options.report is Quiet) {
      @stdio.stdout.write(
        "removed \{@quoting.shell_name(destination, force=true)}\n",
      )
    }
  }
  options.report.transfer(source, destination)
  let retained = !options.remove_destination && existing is Some(_)
  match options.operation {
    Symbolic(force~) =>
      link_source(source, destination, replace=force && retained)
    _ => copy_data(source, destination, options, existing=retained)
  }
  true
}
