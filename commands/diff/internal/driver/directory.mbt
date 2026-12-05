///|
priv struct DirectoryName {
  name : String
  key : Bytes
  position : Int32
}

///|
priv enum NamePair {
  Both(String, String)
  Left(String)
  Right(String)
}

///|
fn name_key(name : String, profile : @textwidth.Profile?) -> Bytes {
  @utf8.encode(
    match profile {
      Some(profile) => @fswalk.fold_name(name, profile)
      None => name
    },
  )
}

///|
async fn directory_names(
  path : String,
  settings : DiffSettings,
  start : Bytes?,
) -> Array[DirectoryName] {
  let entries : Array[DirectoryName] = []
  for name in @fs.readdir(path) {
    if settings.exclusions.matches(name) {
      continue
    }
    let key = name_key(name, settings.name_case)
    if start is Some(first) && key.lexical_compare(first) < 0 {
      continue
    }
    entries.push({ name, key, position: entries.length(), })
  }
  entries.sort_by((a, b) => {
    let order = a.key.lexical_compare(b.key)
    if order == 0 {
      a.position.compare(b.position)
    } else {
      order
    }
  })
  entries
}

///|
// GNU diffutils 3.12 moves an exact spelling to the front of a run of
// case-equivalent names on the side with the smaller current spelling.
fn prefer_exact(
  names : Array[DirectoryName],
  at : Int32,
  other : DirectoryName,
) -> Unit {
  let raw = @utf8.encode(other.name)
  for i = at + 1; i < names.length() && names[i].key == other.key; i = i + 1 {
    let order = @utf8.encode(names[i].name).lexical_compare(raw)
    if order == 0 {
      let exact = names[i]
      for j = i; j > at; j = j - 1 {
        names[j] = names[j - 1]
      }
      names[at] = exact
      break
    }
    if order > 0 {
      break
    }
  }
}

///|
fn match_directory_names(
  left : Array[DirectoryName],
  right : Array[DirectoryName],
) -> Array[NamePair] {
  let pairs : Array[NamePair] = []
  for i = 0, j = 0; i < left.length() || j < right.length(); {
    let order = if i == left.length() {
      1
    } else if j == right.length() {
      -1
    } else {
      left[i].key.lexical_compare(right[j].key)
    }
    if order < 0 {
      pairs.push(Left(left[i].name))
      continue i + 1, j
    }
    if order > 0 {
      pairs.push(Right(right[j].name))
      continue i, j + 1
    }
    if left[i].name != right[j].name {
      if @utf8.encode(left[i].name).lexical_compare(@utf8.encode(right[j].name)) <
        0 {
        prefer_exact(left, i, right[j])
      } else {
        prefer_exact(right, j, left[i])
      }
    }
    pairs.push(Both(left[i].name, right[j].name))
    continue i + 1, j + 1
  }
  pairs
}

///|
async fn InputPath::file_in_directory(
  self : InputPath,
  wanted : String,
  settings : DiffSettings,
) -> (InputPath, LookupDirectory) {
  guard settings.name_case is Some(profile) else {
    return (self.child(wanted), OpenDirectory(self.path))
  }
  let key = @fswalk.fold_name(wanted, profile)
  let mut fallback : String? = None
  let entries = @fs.readdir(self.path) catch {
    _ => return (self.child(wanted), OpenDirectory(self.path))
  }
  for name in entries {
    if settings.exclusions.matches(name) {
      continue
    }
    if name == wanted {
      return (self.child(name), ClosedDirectory)
    }
    if fallback is None && @fswalk.fold_name(name, profile) == key {
      fallback = Some(name)
    }
  }
  // GNU closes the lookup descriptor when it closes the directory stream.
  (self.child(fallback.unwrap_or(wanted)), ClosedDirectory)
}
