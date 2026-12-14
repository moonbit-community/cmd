///|
pub(all) enum Format {
  Paths
  Tabs
}

///|
pub(all) enum Kind {
  File
  Directory
  Link(String)
}

///|
pub struct Entry {
  mut kind : Kind
  children : Map[String, Entry]
}

///|
fn Entry::new() -> Entry {
  { kind: File, children: Map([]), }
}

///|
pub struct Listing {
  root : Entry
  priv format : Format
  priv links : Bool
  priv parents : Array[Entry]
}

///|
pub fn Listing::new(format : Format, links~ : Bool) -> Listing {
  let root = Entry::new()
  { root, format, links, parents: [root], }
}

///|
pub(all) suberror DepthError {
  Orphan(String)
  TooDeep(Int32)
}

///|
pub const MAX_TABS : Int32 = 2048

///|
pub fn Listing::add(self : Listing, line : StringView) -> Unit raise DepthError {
  let line = line.trim_end(chars="\r")
  if line.is_empty() || line.has_prefix("#") {
    return
  }
  let (path, target) = if self.links && line.find(" -> ") is Some(index) {
    (line[:index], Some(line[index + 4:].to_owned()))
  } else {
    (line, None)
  }
  let entry = match self.format {
    Paths => {
      let mut entry = self.root
      for part in path.split("/") {
        if part.is_empty() {
          continue
        }
        entry.kind = Directory
        entry = entry.children.get_or_init(part.to_owned(), Entry::new)
      }
      entry.kind = if path.has_suffix("/") { Directory } else { File }
      entry
    }
    Tabs => {
      let name = path.trim_start(chars="\t")
      let depth = path.length() - name.length()
      if depth >= MAX_TABS {
        raise TooDeep(depth)
      }
      guard self.parents.get(depth) is Some(parent) else {
        raise Orphan(name.to_owned())
      }
      parent.kind = Directory
      let entry = parent.children.get_or_init(name.to_owned(), Entry::new)
      entry.kind = File
      while self.parents.length() > depth + 1 {
        ignore(self.parents.pop())
      }
      self.parents.push(entry)
      entry
    }
  }
  if target is Some(target) {
    entry.kind = Link(target)
  }
}
