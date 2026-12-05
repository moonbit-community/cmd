///|
#derive(Eq)
pub(all) enum Traversal {
  Operands
  Logical
  Physical
}

///|
#derive(Eq)
pub(all) enum Dereference {
  Default
  Referent
  LinkItself
}

///|
pub(all) enum Entry {
  File(@fs.FileKind)
  Directory(traverse~ : Bool)
  Link(traverse~ : Bool)
}

///|
pub(all) suberror LookupError {
  Access(Error)
  Dangling
  CannotDereference(Error)
  CannotChange(Error)
}

///|
fn target(kind : @fs.FileKind, traverse : Bool) -> Entry {
  if kind is Directory {
    Directory(traverse~)
  } else {
    File(kind)
  }
}

///|
async fn link_kind(path : String) -> @fs.FileKind raise LookupError {
  // A trailing slash, "." or ".." already requires directory resolution.
  let directory = path.has_suffix("/") ||
    path == "." ||
    path == ".." ||
    path.has_suffix("/.") ||
    path.has_suffix("/..")
  @fs.kind(path, follow_symlink=directory) catch {
    err => raise Access(err)
  }
}

///|
pub async fn resolve(
  path : String,
  traversal : Traversal,
  dereference : Dereference,
  operand~ : Bool,
  recursive~ : Bool,
) -> Entry raise LookupError {
  let walk = traversal == Logical || (operand && traversal == Operands)
  let follow = match dereference {
    Referent => true
    LinkItself => false
    Default =>
      traversal == Logical || (operand && !(recursive && traversal == Physical))
  }
  if walk && follow {
    let kind = @fs.kind(path) catch {
      @os_error.OsError(NotFound, ..) as err => {
        let dangling = @fs.kind(path, follow_symlink=false) catch {
          @os_error.OsError(NotFound, ..) => raise Access(err)
          other => raise Access(other)
        }
        if dangling == SymLink {
          raise Dangling
        }
        raise Access(err)
      }
      err => raise Access(err)
    }
    return target(kind, true)
  }
  let entry = link_kind(path)
  if entry != SymLink {
    return target(entry, true)
  }
  if !walk && !follow {
    return Link(traverse=false)
  }
  let kind = @fs.kind(path) catch {
    @os_error.OsError(NotFound, ..) if walk && !follow =>
      return Link(traverse=false)
    err if walk => raise Access(err)
    err if dereference == Referent => raise CannotDereference(err)
    err => raise CannotChange(err)
  }
  if follow {
    target(kind, walk)
  } else {
    Link(traverse=walk && kind == Directory)
  }
}
