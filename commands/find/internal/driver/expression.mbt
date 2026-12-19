///|
using @expression {type Action, type Expression, type Parser}

///|
priv struct FindEvaluation {
  outputs : FindOutputs
  debug : FindDebug
  mut zone : @time_zone.Zone?
  batches : Map[Int32, FindBatch]
}

///|
// A missing comparison result cannot safely select a branch under ! or -o.
priv suberror SkipEntry

///|
async fn Expression::evaluate(
  self : Expression,
  entry : Entry,
  context : FindEvaluation,
) -> Bool {
  if self.requires_stat(missing_kind=entry.kind is None) &&
    !entry.ensure_stat(context.debug.stat) {
    return false
  }
  match self {
    Observed(inner, predicate) => {
      let result = inner.evaluate(entry, context)
      predicate.record(result)
      result
    }
    SameFile(reference) =>
      match entry.identity {
        Available(id) => id == reference
        Unavailable(err) => {
          entry.metadata_error(err, "file identity")
          false
        }
        Unloaded => abort("identity was not loaded for -samefile")
      }
    Always(value) => value
    Name(glob, ..) => glob.matches(base_name(entry.path))
    Path(glob, ..) => glob.matches(entry.path)
    Regex(pattern, ..) => pattern.matches(entry.path)
    Kind(wanted) => entry.kind is Some(kind) && wanted.contains(kind_code(kind))
    LinkName(pattern, ..) => {
      guard entry.kind == Some(SymLink) else { return false }
      match pattern {
        AnyTarget => true
        Never => false
        NeedsText => {
          entry.missing_link_text()
          raise SkipEntry
        }
      }
    }
    Empty => entry.is_empty()
    Filesystem(name, ..) => {
      guard entry.mount() is Some(mount) else { raise SkipEntry }
      mount.kind == name
    }
    Size(comparison, value, _) | Inode(comparison, value) => {
      let actual = if self is Size(_, _, unit) {
        guard entry.byte_size() is Some(bytes) else { return false }
        @expression.size_units(bytes, unit)
      } else {
        entry.inode()
      }
      let matched = match comparison {
        Exact => actual == value
        Less => actual < value
        Greater => actual > value
      }
      matched
    }
    TimeAge(kind, query, ..) => {
      guard entry.timestamp(kind) is Some(timestamp) else { return false }
      query.matches(timestamp)
    }
    Newer(source_kind, reference, ..) => {
      guard entry.timestamp(source_kind) is Some(source) else { return false }
      @fsops.compare_timestamps(source, reference) > 0
    }
    Used(query) => {
      guard entry.timestamp(AccessTime) is Some(atime) &&
        entry.timestamp(StatusChangeTime) is Some(ctime) else {
        return false
      }
      query.matches_used(atime, ctime)
    }
    Readable => find_access(entry.path, 'r')
    Writable => find_access(entry.path, 'w')
    Executable => find_access(entry.path, 'x')
    XKind(wanted) => entry.followed_kind_matches(wanted, context.debug.stat)
    Action(action) => action.execute(entry, context)
    Prune => {
      if entry.directory is Some(directory) {
        directory.pruned = true
      }
      true
    }
    Comma(left, right) => {
      ignore(left.evaluate(entry, context))
      right.evaluate(entry, context)
    }
    Not(inner) => !inner.evaluate(entry, context)
    And(left, right) =>
      left.evaluate(entry, context) && right.evaluate(entry, context)
    Or(left, right) =>
      left.evaluate(entry, context) || right.evaluate(entry, context)
  }
}
