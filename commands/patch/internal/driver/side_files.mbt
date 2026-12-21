///|
async fn install_side_file(
  path : String,
  data : Bytes,
  permission~ : Int32,
  replace~ : Bool,
) -> @fs.File {
  let temporary = @tempio.Directory::new(
    prefix=".patch-",
    parent=Some(@fsops.dirname(path)),
  )
  defer temporary.close()
  let staged = temporary.path() + "/output"
  let file = @fs.open(
    staged,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission~,
  )
  errdefer file.close()
  file.write(data)
  @fs.rename(staged, path, replace~)
  file
}

///|
priv enum RejectFile {
  Append(@fs.File)
  Create(String)
  Replace(String)
}

///|
async fn prepare_reject(
  outputs : Map[String, @fs.File],
  path : String,
  name : String,
  explicit~ : Bool,
) -> RejectFile {
  if outputs.get(path) is Some(file) {
    return Append(file)
  }
  if @fsops.kind_if_exists(path) is Some(existing) {
    if explicit {
      raise @hunks.PatchError(
        "existing --reject-file requires no-follow truncation; choose a new --reject-file",
      )
    }
    if existing != Regular && existing != SymLink {
      raise @hunks.PatchError("unsupported reject file type: '\{name}'")
    }
  }
  if explicit {
    Create(path)
  } else {
    Replace(path)
  }
}

///|
async fn RejectFile::write(
  self : RejectFile,
  outputs : Map[String, @fs.File],
  data : Bytes,
) -> Unit {
  match self {
    Append(file) => file.write(data)
    Create(path) => {
      let file = @fs.open(
        path,
        mode=WriteOnly,
        create_mode=CreateNew,
        permission=0o666,
      )
      outputs[path] = file
      file.write(data)
    }
    Replace(path) =>
      outputs[path] = install_side_file(
        path,
        data,
        permission=0o666,
        replace=true,
      )
  }
}
