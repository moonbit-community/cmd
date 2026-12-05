///|
priv struct ChangeOptions {
  mode : @mode.Selection
  traversal : @permissions.Traversal
  dereference : @permissions.Dereference
  recursive : Bool
  guarded_root : @xfs.FileIdentity?
  verbose : Bool
  silent : Bool
}

///|
fn error_message(error : Error) -> String {
  match error {
    @os_error.OsError(NotFound, ..) => "No such file or directory"
    @os_error.OsError(NotDirectory, ..) => "Not a directory"
    @os_error.OsError(AccessDenied, raw_code=1, ..) => "Operation not permitted"
    @os_error.OsError(AccessDenied, ..) => "Permission denied"
    @os_error.OsError(_, raw_code=40, ..) if @async.platform is Linux =>
      "Too many levels of symbolic links"
    @os_error.OsError(_, raw_code=62, ..) if @async.platform is MacOS =>
      "Too many levels of symbolic links"
    _ => error.to_string()
  }
}

///|
async fn ChangeOptions::inaccessible(
  self : ChangeOptions,
  quoted : String,
  message : String,
) -> Bool {
  if !self.silent {
    @stdio.stderr.text.write("chmod: " + message + "\n")
  }
  if self.verbose {
    @stdio.stdout.text.write(quoted + " could not be accessed\n")
  }
  false
}

///|
async fn ChangeOptions::apply_mode(
  self : ChangeOptions,
  path : String,
  quoted : String,
  kind : @fs.FileKind,
) -> Bool {
  let bits = match self.mode {
    Symbolic(_) if kind != Regular => {
      @stdio.stderr.text.write(
        "chmod: symbolic assignments are limited to regular files: " +
        quoted +
        "\n",
      )
      return false
    }
    Symbolic(bits) | Numeric(bits) => bits
  }
  @fs.chmod(path, bits) catch {
    error => {
      if !self.silent {
        @stdio.stderr.text.write(
          "chmod: changing permissions of " +
          quoted +
          ": " +
          error_message(error) +
          "\n",
        )
      }
      return false
    }
  }
  if self.verbose {
    let octal = bits.to_string(radix=8)
    let padding = "0000"[:4 - octal.length()]
    @stdio.stdout.text.write(
      "mode of \{quoted} changed to \{padding}\{octal}\n",
    )
  }
  true
}

///|
async fn ChangeOptions::change(
  self : ChangeOptions,
  path : String,
  operand~ : Bool,
  ancestors~ : Array[@xfs.FileIdentity],
) -> Bool {
  let quoted = @quoting.shell_name(path, force=true)
  let entry = @permissions.resolve(
    path,
    self.traversal,
    self.dereference,
    operand~,
    recursive=self.recursive,
  ) catch {
    @permissions.Access(err) =>
      return self.inaccessible(
        quoted,
        "cannot access " + quoted + ": " + error_message(err),
      )
    @permissions.Dangling =>
      return self.inaccessible(
        quoted,
        "cannot operate on dangling symlink " + quoted,
      )
    @permissions.CannotDereference(err) =>
      return self.inaccessible(
        quoted,
        "cannot dereference " + quoted + ": " + error_message(err),
      )
    @permissions.CannotChange(err) => {
      if !self.silent {
        @stdio.stderr.text.write(
          "chmod: changing permissions of " +
          quoted +
          ": " +
          error_message(err) +
          "\n",
        )
      }
      return false
    }
  }
  let descend = self.recursive &&
    entry is (Directory(traverse=true) | Link(traverse=true))
  let need_id = (
      self.guarded_root is Some(_) &&
      entry is (Directory(_) | Link(traverse=true))
    ) ||
    (descend && self.traversal == Logical)
  let id = if need_id {
    let id = @xfs.identity(path) catch {
      @xfs.IOError(reason) =>
        return self.inaccessible(
          quoted,
          "cannot identify " + quoted + ": " + reason,
        )
    }
    guard id is Some(id) else {
      return self.inaccessible(
        quoted,
        "directory identity unavailable for " + quoted,
      )
    }
    if self.guarded_root == Some(id) {
      let same_root = if path == "/" { "" } else { " (same as '/')" }
      @stdio.stderr.text.write(
        "chmod: it is dangerous to operate recursively on \{quoted}\{same_root}\nchmod: use --no-preserve-root to override this failsafe\n",
      )
      return false
    }
    Some(id)
  } else {
    None
  }
  let mut ok = match entry {
    File(kind) => self.apply_mode(path, quoted, kind)
    Directory(_) => self.apply_mode(path, quoted, Directory)
    Link(_) if self.dereference == LinkItself && @async.platform is MacOS => {
      @stdio.stderr.text.write(
        "chmod: cannot change symbolic link permissions on this host: " +
        quoted +
        "\n",
      )
      false
    }
    Link(_) => {
      if self.verbose {
        @stdio.stdout.text.write(
          "neither symbolic link " + quoted + " nor referent has been changed\n",
        )
      }
      true
    }
  }
  if !descend || (!ok && entry is Directory(_)) {
    return ok
  }
  if id is Some(id) {
    if ancestors.contains(id) {
      return ok
    }
    ancestors.push(id)
  }
  defer (if id is Some(_) { ignore(ancestors.pop()) })
  let entries = @fs.readdir(
    path,
    include_hidden=true,
    include_special=false,
    sort=true,
  ) catch {
    error => {
      if !self.silent {
        @stdio.stderr.text.write(
          "chmod: cannot read directory " +
          quoted +
          ": " +
          error_message(error) +
          "\n",
        )
      }
      return false
    }
  }
  for entry in entries {
    if !self.change(
        @path.Path(path).join(Path(entry)).to_string(),
        operand=false,
        ancestors~,
      ) {
      ok = false
    }
  }
  ok
}
