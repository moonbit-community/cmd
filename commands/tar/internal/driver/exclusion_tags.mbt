///|
priv enum TagFile {
  Cache
  Named(String)
  BytePath(Bytes)
}

///|
priv enum TagContents {
  Tag
  Directory
  Neither
}

///|
priv struct ExclusionTag {
  operand : Int32
  marker : TagFile
  keep : TagContents
}

///|
let cache_signature : Bytes = b"Signature: 8a477f597d28d172789f06886806bc55"

///|
async fn ExclusionTag::find_marker(
  self : ExclusionTag,
  directory : String,
  quoting : NameQuoting,
) -> String? {
  let name = match self.marker {
    Cache => "CACHEDIR.TAG"
    Named(name) => name
    BytePath(raw) =>
      raise TarBytes(
        quoting.name(raw, colon=true) +
        b": non-UTF-8 filenames require a byte-path filesystem API",
      )
  }
  guard !name.is_empty() else { return None }
  let path = if @path.Path(name).is_absolute() {
    name
  } else {
    directory + "/" + name
  }
  let matches = try {
    match @fs.kind(path, follow_symlink=true) {
      Regular => {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        !(self.marker is Cache) ||
        file.read_exactly(cache_signature.length()) == cache_signature
      }
      Directory => !(self.marker is Cache)
      _ => false
    }
  } catch {
    @os_error.OsError(_, ..)
    | @io.ReaderError::UnexpectedEof
    | @io.ReaderError::TransportError(@os_error.OsError(_, ..), ..) => false
    error => raise error
  }
  if matches {
    Some(name)
  } else {
    None
  }
}

///|
async fn MemberOptions::tagged_directory(
  self : MemberOptions,
  operand : Int32,
  source : String,
  name : String,
  position : Int32,
  verbose~ : Bool,
  messages : Array[(Int32, Bytes)],
) -> @archivefs.DirectoryEntries {
  for i = self.tags.length() - 1; i >= 0; i = i - 1 {
    let tag = self.tags[i]
    guard tag.operand <= operand &&
      tag.find_marker(source, self.quoting) is Some(marker) else {
      continue
    }
    if verbose && (tag.keep is Neither || self.names[operand].options.recursive) {
      let directory = if name.has_suffix("/") { name } else { name + "/" }
      let (before, message) = if tag.keep is Neither {
        (position, b"; directory not dumped\n")
      } else {
        (position + 1, b"; contents not dumped\n")
      }
      messages.push(
        (
          before,
          b"tar: " +
          self.quoting.name(@utf8.encode(directory), colon=true) +
          b": contains a cache directory tag " +
          self.quoting.name(@utf8.encode(marker)) +
          message,
        ),
      )
    }
    return match tag.keep {
      Tag => OnlyChild(marker)
      Directory => DirectoryOnly
      Neither => OmitDirectory
    }
  }
  AllChildren
}
