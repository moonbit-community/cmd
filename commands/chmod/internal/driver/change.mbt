///|
priv struct ChangeOptions {
  mode : @mode.Selection
  recursive : Bool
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
    _ => error.to_string()
  }
}

///|
async fn ChangeOptions::inaccessible(
  self : ChangeOptions,
  path : String,
  message : String,
) -> Bool {
  if !self.silent {
    @stdio.stderr.text.write("chmod: " + message + "\n")
  }
  if self.verbose {
    @stdio.stdout.text.write(
      @quoting.shell_name(path, force=true) + " could not be accessed\n",
    )
  }
  false
}

///|
async fn ChangeOptions::change(
  self : ChangeOptions,
  path : String,
  operand~ : Bool,
) -> Bool {
  let quoted = @quoting.shell_name(path, force=true)
  let entry = @fs.kind(path, follow_symlink=false) catch {
    error =>
      return self.inaccessible(
        path,
        "cannot access " + quoted + ": " + error_message(error),
      )
  }
  let kind = if entry is SymLink {
    if !operand {
      if self.verbose {
        @stdio.stdout.text.write(
          "neither symbolic link " + quoted + " nor referent has been changed\n",
        )
      }
      return true
    }
    @fs.kind(path) catch {
      @os_error.OsError(NotFound, ..) =>
        return self.inaccessible(
          path,
          "cannot operate on dangling symlink " + quoted,
        )
      error =>
        return self.inaccessible(
          path,
          "cannot access " + quoted + ": " + error_message(error),
        )
    }
  } else {
    entry
  }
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
    let padding = if octal.length() < 4 {
      "0000"[:4 - octal.length()]
    } else {
      ""[:]
    }
    @stdio.stdout.text.write(
      "mode of \{quoted} changed to \{padding}\{octal}\n",
    )
  }
  if !self.recursive || kind != Directory {
    return true
  }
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
  let mut ok = true
  for entry in entries {
    if !self.change(
        @path.Path(path).join(Path(entry)).to_string(),
        operand=false,
      ) {
      ok = false
    }
  }
  ok
}
