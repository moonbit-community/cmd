///|
async fn MemberOptions::collect(
  self : MemberOptions,
  parsed : @args.ParsedArgs,
  settings : ArchiveOptions,
  index_id : @xfs.FileIdentity?,
  previous : Map[String, Int64],
  threshold~ : @fsops.FileTimestamp?,
  track_times~ : Bool,
  verbose~ : Bool,
) -> (Array[@archivefs.Member], Array[Int64], Array[(Int32, Bytes)]) {
  let filtering = settings.operation is Some(Update) || threshold is Some(_)
  let quoting = settings.quoting
  let paths = self.names.map(operand => {
    @utf8.decode(operand.name, ignore_bom=false) catch {
      _ =>
        raise TarBytes(
          quoting.name(operand.name, colon=true) +
          b": non-UTF-8 filenames require a byte-path filesystem API",
        )
    }
  })
  let errors : Array[(Int32, Bytes)] = []
  let warn_missing = parsed.contains("ignore-failed-read")
  let source_times : Array[Int64] = []
  let mut notice = 0
  fn append_notices(operand : Int32, position : Int32) {
    while self.actions.get(notice) is Some((before, action)) &&
          before <= operand {
      if action is Report(message) {
        errors.push((position, message))
      }
      notice += 1
    }
  }
  let ignores : Array[DirectoryIgnore] = []
  let devices : Map[Int32, UInt64] = Map([])
  let mounts = @mountinfo.Table::new()
  let stay_on_device = parsed.contains("one-file-system")
  let collected = @archivefs.collect(
    paths,
    dereference=parsed.contains("dereference"),
    include_file?=if filtering {
      Some((source, name) => {
        let modified = @fsops.read_file_timestamp(source, ModificationTime)
        if previous.get(name) is Some(old_time) && modified.seconds <= old_time {
          return false
        }
        guard threshold is Some(threshold) else { return true }
        @fsops.compare_timestamps(modified, threshold) > 0 ||
        (
          parsed.contains("newer") &&
          @fsops.compare_timestamps(
            @fsops.read_file_timestamp(source, StatusChangeTime),
            threshold,
          ) >
          0
        )
      })
    } else {
      None
    },
    on_mtime?=if track_times { Some(t => source_times.push(t)) } else { None },
    check_source?=index_id.map(id => {
      source => {
        guard @xfs.identity(source) is Some(input) else {
          raise @archivefs.ArchiveError("cannot identify input file: " + source)
        }
        if input == id {
          raise @archivefs.ArchiveError(
            "index file is also an input file: " + source,
          )
        }
      }
    }),
    recursive=self.options.recursive,
    preserve_names=true,
    hard_dereference=filtering || parsed.contains("hard-dereference"),
    on_operand=append_notices,
    inspect_directory?=if self.tags.is_empty() &&
      self.ignores.is_empty() &&
      !stay_on_device {
      None
    } else {
      Some((i, source, name, position) => {
        if stay_on_device {
          let device = mounts
            .lookup(@mountinfo.file_numbers(source, Directory).mount_id)
            .device()
          if devices.get_or_init(i, () => device) != device {
            return DirectoryOnly
          }
        }
        let children = self.tagged_directory(
          i,
          source,
          name,
          position,
          verbose=verbose && settings.warnings.cachedir,
          errors,
        )
        if children is AllChildren &&
          !self.ignores.is_empty() &&
          self.names[i].options.recursive {
          self.read_ignores(ignores, i, source)
        }
        children
      })
    },
    directory_for_operand=i => {
      self.directories.0[self.names[i].directory].resolved.unwrap()
    },
    order_children=children => settings.order.apply(children),
    missing=(position, name, kind) => {
      if !warn_missing {
        self.failed = true
      }
      if name.is_empty() {
        errors.push(
          (position, b"tar: Substituting `.' for empty member name\n"),
        )
      }
      if warn_missing && !settings.warnings.failed_read {
        return
      }
      let reason = if kind == NotDirectory {
        "Not a directory"
      } else {
        "No such file or directory"
      }
      errors.push(
        (
          position,
          b"tar: " +
          quoting.name(@utf8.encode(name), colon=true) +
          @utf8.encode(
            (if warn_missing { ": Warning: " } else { ": " }) +
            "Cannot stat: " +
            reason +
            "\n",
          ),
        ),
      )
    },
    for_operand=i => {
      let operand = self.names[i]
      ignores.clear()
      let active = self.rules[:operand.exclusions]
      let exclude = if active.is_empty() && self.ignores.is_empty() {
        None
      } else {
        Some(path => @ustar.excluded(active, path) || ignored(ignores, path))
      }
      { recursive: operand.options.recursive, exclude, }
    },
  )
  append_notices(paths.length(), collected.length())
  (collected, source_times, errors)
}
