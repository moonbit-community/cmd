///|
pub(all) struct NameOptions {
  transforms : Transforms
  strip : Int32
  top : String?
}

///|
pub fn Transforms::stored(
  self : Transforms,
  input : Array[@archivefs.Member],
) -> Array[@archivefs.Member] raise {
  guard !self.rules.is_empty() else { return input }
  let mut remaining = @archivefs.MAX_BYTES
  input.map(item => {
    let directory = item.content is Directory
    let source = if directory {
      item.name.trim_end(chars="/").to_owned()
    } else {
      item.name
    }
    let path = self.apply(source, scope => scope.paths)
    let name = if directory && !path.has_suffix("/") {
      path + "/"
    } else {
      path
    }
    remaining -= name.length()
    let content = match item.content {
      HardLink(target) => {
        let link = self.apply(target, scope => scope.hard)
        remaining -= link.length()
        @archivefs.HardLink(link)
      }
      other => other
    }
    guard remaining >= 0 else {
      raise @archivefs.ArchiveError("transformed names exceed archive limit")
    }
    { name, content, }
  })
}

///|
fn strip_components(name : String, count : Int32) -> String {
  guard count > 0 else { return name }
  let mut rest = name[:]
  for i = 0; i < count; i = i + 1 {
    guard rest.trim_start(chars="/").split_once("/") is Some((_, tail)) else {
      return ""
    }
    rest = tail
  }
  rest.to_owned()
}

///|
fn under_top(top : String, name : String) -> String {
  if name.is_empty() || name == "." {
    return top
  }
  let mut path = name[:]
  while path.has_prefix("./") {
    path = path[2:].trim_start(chars="/")
  }
  if path == top || path.has_prefix(top + "/") {
    return name
  }
  // Archive paths use slashes on all platforms. Keep '..' components for
  // the extraction plan to reject instead of resolving them here.
  let parts = []
  for component in (top + "/" + name).split("/") {
    if !component.is_empty() && component != "." {
      parts.push(component.to_owned())
    }
  }
  (if top.has_prefix("/") { "/" } else { "" }) + parts.join("/")
}

///|
fn Transforms::read_path(
  self : Transforms,
  source : String,
  hard_link~ : Bool,
  emit : (Record) -> Unit,
) -> String raise {
  let path = self.apply(source, scope => {
    if hard_link {
      scope.hard
    } else {
      scope.paths
    }
  })
  // Leave unmodified archive names to the normal extraction checks.
  if path == source {
    return path
  }
  if path.is_empty() {
    emit(EmptyName(hard_link~))
    return "."
  }
  // GNU tar drops everything through the last parent component.
  let start = if path == ".." || path.has_suffix("/..") {
    path.length()
  } else if path.rev_find("/../") is Some(i) {
    i + 4
  } else if path.has_prefix("../") {
    3
  } else {
    0
  }
  let rest = path[start:].trim_start(chars="/")
  if rest.length() == path.length() {
    return path
  }
  emit(
    RemovedPrefix(path[:path.length() - rest.length()].to_owned(), hard_link~),
  )
  if rest.is_empty() {
    "."
  } else {
    rest.to_owned()
  }
}

///|
fn NameOptions::resolve(
  self : NameOptions,
  entry : Entry,
  emit : (Record) -> Unit,
) -> (Entry, String) raise {
  let transforms = self.transforms
  let source = entry.name.trim_end(chars="/").to_owned()
  let path = transforms.read_path(source, hard_link=false, emit)
  let stripped = strip_components(path, self.strip)
  let name = match self.top {
    Some(top) => under_top(top, stripped)
    None => stripped
  }
  // Hard-link targets are archive names. Symbolic links contain literal
  // paths and neither kind gets a top-level directory prefix.
  let target = match entry.data {
    Stored(HardLink(link)) =>
      strip_components(
        transforms.read_path(link, hard_link=true, emit),
        self.strip,
      )
    Stored(Special) if entry.header[156] == b'2' && !transforms.rules.is_empty() => {
      let link = match entry.attributes.link {
        Some(link) => link
        None => text(entry.header, 157, 100)
      }
      transforms.apply(link, scope => scope.symbolic)
    }
    _ => return (entry, name)
  }
  ({ ..entry, attributes: { ..entry.attributes, link: Some(target), }, }, name)
}
