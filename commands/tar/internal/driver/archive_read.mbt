///|
priv struct ArchiveRead {
  path : String
  gzip : Bool
  ignore_zeros : Bool
  pax : @ustar.PaxOptions
  label : String?
  same_order : Bool
  occurrence : UInt64
  start : String?
  strip : Int32
  mut bytes : Bytes?
}

///|
async fn ArchiveRead::data(self : ArchiveRead) -> Bytes {
  if self.bytes is Some(bytes) {
    return bytes
  }
  let input = @archivefs.read_archive(self.path)
  let gzip_header = input.has_prefix(b"\x1f\x8b")
  if self.path == "-" && gzip_header && !self.gzip {
    raise @archivefs.ArchiveError(
      "Archive is compressed. Use -z option\ntar: Error is not recoverable: exiting now",
    )
  }
  if input.is_empty() && !self.gzip {
    raise @archivefs.ArchiveError(
      "This does not look like a tar archive\ntar: Exiting with failure status due to previous errors",
    )
  }
  let bytes = if self.gzip || gzip_header {
    @gzip.decompress(input, max_output_bytes=@archivefs.MAX_BYTES)
  } else {
    input
  }
  self.bytes = Some(bytes)
  bytes
}

///|
async fn ArchiveRead::scan(
  self : ArchiveRead,
  members : MemberOptions,
  validate_tail~ : Bool,
  block_numbers~ : Bool = false,
  omitted_dirs~ : Bool = false,
  until_next_name~ : Bool = false,
  label_only~ : Bool = false,
) -> (@ustar.Selection, Array[@ustar.Record]) {
  let selection = @ustar.Selection::new(
    members.names,
    occurrence=self.occurrence,
    options=members.options,
    rules=members.rules,
    same_order=self.same_order,
    start?=self.start,
    last_directory=members.directories.0.length() - 1,
  )
  let records = []
  @ustar.scan(
    self.data(),
    ignore_zeros=self.ignore_zeros,
    pax=self.pax,
    label_only~,
    selection~,
    validate_tail~,
    block_numbers~,
    omitted_dirs~,
    stop_before_name?=if until_next_name {
      Some(members.names.length())
    } else {
      None
    },
    record => records.push(record),
  )
  if self.label is Some(pattern) {
    guard records.get(0) is Some(Volume(volume)) && volume.block == 0 else {
      raise @archivefs.ArchiveError(
        "Archive not labeled to match '\{pattern}'\ntar: Error is not recoverable: exiting now",
      )
    }
    guard @fswalk.Glob::compile(pattern, match_slash=true).matches(volume.name) else {
      raise @archivefs.ArchiveError(
        "Volume '\{volume.name}' does not match '\{pattern}'\ntar: Error is not recoverable: exiting now",
      )
    }
  }
  (selection, records)
}

///|
fn MemberOptions::plan_targets(
  self : MemberOptions,
  records : ArrayView[@ustar.Record],
  strip~ : Int32,
  skip_existing~ : Bool = false,
  visit : (String, @archivefs.Member, @archivefs.ExtractionTarget) -> Unit,
) -> Unit raise {
  let plan = @archivefs.ExtractionPlan::new(skip_existing~)
  let mut directory = 0
  for record in records {
    match record {
      ChangeDirectory(index) => directory = index
      Selected(entry) => {
        let name = entry.strip_name(strip)
        if !name.is_empty() {
          let root = self.directories.0[directory].destination
          let output : @archivefs.Member = { name, content: entry.content, }
          let target = plan.add(output, directory=root).unwrap()
          visit(root, output, target)
        }
      }
      _ => ()
    }
  }
}

///|
priv struct PlannedLists {
  archive : ArchiveRead
  entries : Map[String, @archivefs.Content]
  mut operand_count : Int32
}

///|
priv enum PlannedPath {
  Found(String, @archivefs.Content)
  Missing
  FileParent
}

///|
fn list_path(root : String, name : String) -> String {
  let path = @path.Path(name)
  let full = if path.is_absolute() { path } else { @path.Path(root).join(path) }
  let key = destination_prefix(full.normalize().to_string())
    .trim_end(chars="/")
    .to_owned()
  if @path.sep == '\\' {
    key.to_lower()
  } else {
    key
  }
}

///|
/// Ordered extraction may read a list produced by an earlier member. Only
/// members selected and validated before this name request can supply it.
async fn PlannedLists::find(
  self : PlannedLists,
  members : MemberOptions,
  name : String,
) -> PlannedPath {
  let base = members.directories.0[0].destination
  let key = list_path(base, name)
  if !self.entries.contains(key) && members.names.length() > self.operand_count {
    self.operand_count = members.names.length()
    let (_, records) = self.archive.scan(
      members,
      validate_tail=false,
      until_next_name=true,
    )
    members.plan_targets(records, strip=self.archive.strip, (root, output, _) => {
      let path = list_path(root, output.name)
      self.entries[path] = output.content
      let base = list_path(root, ".")
      let mut child = path
      while child != base {
        let folder = destination_prefix(@path.Path(child).dirname().to_string())
        if folder == base || folder == child || self.entries.contains(folder) {
          break
        }
        self.entries[folder] = Directory
        child = folder
      }
    })
  }
  let spelling = destination_prefix(name)
  for offset = 0; spelling[offset:].find("/") is Some(slash); {
    let end = offset + slash
    if end > 0 &&
      self.entries.get(list_path(base, spelling[:end].to_owned()))
      is Some(Regular(_)) {
      return FileParent
    }
    continue end + 1
  }
  match self.entries.get(key) {
    Some(content) => Found(key, content)
    None => Missing
  }
}

///|
async fn MemberOptions::planned_path(
  self : MemberOptions,
  path : String,
) -> PlannedPath {
  if self.planned_lists is Some(lists) && path != "-" && !path.is_empty() {
    lists.find(self, path)
  } else {
    Missing
  }
}
