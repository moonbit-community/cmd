///|
async fn warn_pattern() -> Unit {
  @stdio.stderr.text.write(
    "tar: Pattern matching characters used in file names\ntar: Use --wildcards to enable pattern matching, or --no-wildcards to suppress this warning\n",
  )
}

///|
fn looks_like_pattern(name : Bytes) -> Bool {
  for i = 0; i < name.length(); {
    match name[i] {
      b'*' | b'?' | b'[' => return true
      b'\\' => continue i + 2
      _ => continue i + 1
    }
  }
  false
}

///|
priv struct NameQuoting {
  mut style : @quoting.Style
  extra : Set[Byte]
  profile : @textwidth.Profile
}

///|
priv struct Warnings {
  existing_file : Bool
  failed_read : Bool
  cachedir : Bool
  filename_with_nuls : Bool
}

///|
fn Warnings::all(enabled : Bool) -> Warnings {
  {
    existing_file: enabled,
    failed_read: enabled,
    cachedir: enabled,
    filename_with_nuls: enabled,
  }
}

///|
fn Warnings::change(self : Warnings, value : String) -> Warnings raise {
  if value == "none" {
    return Warnings::all(false)
  }
  let enable = !value.has_prefix("no-")
  let key = if enable { value } else { value[3:].to_owned() }
  // All GNU categories take part in abbreviation and ambiguity checks.
  let category = @cli.gnu_choice("--warning", key, [
    ["all"],
    ["alone-zero-block"],
    ["bad-dumpdir"],
    ["cachedir"],
    ["contiguous-cast"],
    ["file-changed"],
    ["file-ignored"],
    ["file-removed"],
    ["file-shrank"],
    ["file-unchanged"],
    ["filename-with-nuls"],
    ["ignore-archive"],
    ["ignore-newer"],
    ["new-directory"],
    ["rename-directory"],
    ["symlink-cast"],
    ["timestamp"],
    ["unknown-cast"],
    ["unknown-keyword"],
    ["xdev"],
    ["decompress-program"],
    ["existing-file"],
    ["xattr-write"],
    ["record-size"],
    ["failed-read"],
    ["missing-zero-blocks"],
    ["verbose"],
  ]) catch {
    @cli.CliError(message~, ..) => raise @archivefs.ArchiveError(message)
  }
  match category {
    "all" => Warnings::all(enable)
    "cachedir" => { ..self, cachedir: enable, }
    "existing-file" | "verbose" => { ..self, existing_file: enable, }
    "failed-read" => { ..self, failed_read: enable, }
    "filename-with-nuls" => { ..self, filename_with_nuls: enable, }
    _ => self
  }
}

///|
fn NameQuoting::name(
  self : NameQuoting,
  raw : BytesView,
  colon~ : Bool = false,
) -> Bytes {
  let extra = if colon && !self.extra.contains(b':') {
    let with_colon = self.extra.copy()
    with_colon.insert(b':')
    with_colon
  } else {
    self.extra
  }
  self.style.quote(raw, profile=self.profile, extra~)
}
