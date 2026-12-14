///|
priv enum MemberArgument {
  Name(Bytes)
  Option(String, Bytes?)
}

///|
fn member_option(name : String) -> Bool {
  match name {
    "add-file"
    | "directory"
    | "files-from"
    | "null"
    | "no-null"
    | "verbatim-files-from"
    | "no-verbatim-files-from"
    | "unquote"
    | "no-unquote"
    | "recursion"
    | "no-recursion"
    | "anchored"
    | "no-anchored"
    | "ignore-case"
    | "no-ignore-case"
    | "wildcards"
    | "no-wildcards"
    | "wildcards-match-slash"
    | "no-wildcards-match-slash"
    | "exclude-ignore"
    | "exclude-ignore-recursive"
    | "exclude-vcs-ignores"
    | "exclude-vcs"
    | "exclude-backups"
    | "exclude-caches"
    | "exclude-caches-under"
    | "exclude-caches-all"
    | "exclude-tag"
    | "exclude-tag-under"
    | "exclude-tag-all"
    | "exclude"
    | "exclude-from" => true
    _ => false
  }
}

///|
#derive(Eq)
priv enum ListIdentity {
  Physical(@xfs.FileIdentity)
  Canonical(String)
}

///|
priv enum MemberAction {
  Report(Bytes)
  OpenDirectory(Int32)
  Stop(Bytes)
}

///|
priv struct MemberOptions {
  names : Array[@ustar.Operand]
  rules : Array[@ustar.PathPattern]
  tags : Array[ExclusionTag]
  ignores : Array[IgnoreFile]
  mut options : @ustar.MatchOptions
  trailing : Array[String]
  mut fatal : Bytes?
  directories : Directories
  mut directory : Int32
  mut unquote : Bool
  mut nul : Bool
  mut verbatim : Bool
  mut stdin_owner : String?
  seen : Array[(ListIdentity, String)]
  planned_lists : PlannedLists?
  actions : Array[(Int32, MemberAction)]
  mut failed : Bool
  create : Bool
  quoting : NameQuoting
  warnings : Warnings
}

///|
async fn MemberOptions::new(
  create~ : Bool,
  quoting~ : NameQuoting,
  warnings~ : Warnings,
  archive_stdin~ : Bool,
  may_change_directory~ : Bool,
  planned_lists? : PlannedLists,
) -> MemberOptions {
  {
    names: [],
    rules: [],
    tags: [],
    ignores: [],
    options: @ustar.default_options,
    trailing: [],
    fatal: None,
    directories: Directories::new(
      if may_change_directory {
        @fs.realpath(".")
      } else if create {
        ""
      } else {
        "."
      },
    ),
    directory: 0,
    unquote: true,
    nul: false,
    verbatim: false,
    stdin_owner: if archive_stdin {
      Some("-f")
    } else {
      None
    },
    seen: [],
    planned_lists,
    actions: [],
    failed: false,
    create,
    quoting,
    warnings,
  }
}

///|
fn MemberOptions::notice(
  self : MemberOptions,
  text : Bytes,
  failed~ : Bool = false,
) -> Unit {
  self.actions.push((self.names.length(), Report(b"tar: " + text + b"\n")))
  if failed {
    self.failed = true
  }
}

///|
fn MemberOptions::filename(self : MemberOptions, value : Bytes) -> String raise {
  @utf8.decode(value, ignore_bom=false) catch {
    _ =>
      raise TarBytes(
        self.quoting.name(value, colon=true) +
        b": non-UTF-8 filenames require a byte-path filesystem API",
      )
  }
}

///|
fn MemberOptions::add(self : MemberOptions, name : Bytes) -> Unit {
  self.names.push({
    name,
    options: self.options,
    exclusions: self.rules.length(),
    directory: self.directory,
  })
  self.trailing.clear()
}

///|
async fn MemberOptions::consume(
  self : MemberOptions,
  args : ArrayView[MemberArgument],
  origin : String?,
) -> Unit {
  for argument in args {
    match argument {
      Name(raw) | Option("add-file", Some(raw)) => {
        let name = @ustar.chop_slashes(raw)
        self.add(if self.unquote { @ustar.unquote_name(name) } else { name })
      }
      Option("files-from", Some(raw)) => {
        self.read_list(self.filename(raw), origin)
        self.trailing.clear()
      }
      Option(option, value) => self.set_option(option, value)
    }
  }
}

///|
async fn MemberOptions::set_option(
  self : MemberOptions,
  option : String,
  value : Bytes?,
) -> Unit {
  let options = self.options
  match option {
    "unquote" | "no-unquote" => self.unquote = option == "unquote"
    "null" | "no-null" => {
      self.nul = option == "null"
      self.verbatim = self.nul
    }
    "verbatim-files-from" | "no-verbatim-files-from" =>
      self.verbatim = option == "verbatim-files-from"
    "directory" => {
      let arg = self.filename(value.unwrap())
      self.directory = self.directories.add(
        arg,
        create=self.create,
        unquote=self.unquote,
      )
      if self.create {
        ignore(self.directories.open(self.directory, self.quoting))
      } else {
        self.actions.push((self.names.length(), OpenDirectory(self.directory)))
      }
    }
    "recursion" | "no-recursion" =>
      self.options = { ..options, recursive: option == "recursion", }
    "anchored" | "no-anchored" =>
      self.options = { ..options, anchored: Some(option == "anchored"), }
    "ignore-case" | "no-ignore-case" =>
      self.options = { ..options, insensitive: option == "ignore-case", }
    "wildcards" | "no-wildcards" =>
      self.options = {
        ..options,
        wildcards: if option == "wildcards" {
          Enabled
        } else {
          Disabled
        },
      }
    "wildcards-match-slash" | "no-wildcards-match-slash" =>
      self.options = {
        ..options,
        match_slash: option == "wildcards-match-slash",
      }
    "exclude-ignore" | "exclude-ignore-recursive" =>
      if self.create {
        let file = self.filename(value.unwrap())
        self.ignores.push({
          operand: self.names.length(),
          file,
          inherited: file != ".cvsignore",
        })
      }
    "exclude-vcs-ignores" =>
      if self.create {
        for file in [".gitignore", ".cvsignore", ".hgignore", ".bzrignore"] {
          self.ignores.push({
            operand: self.names.length(),
            file,
            inherited: true,
          })
        }
      }
    "exclude-vcs" => self.rules.push(@ustar.PathPattern::vcs())
    "exclude-backups" => self.rules.push(@ustar.PathPattern::backups())
    "exclude-caches"
    | "exclude-caches-under"
    | "exclude-caches-all"
    | "exclude-tag"
    | "exclude-tag-under"
    | "exclude-tag-all" =>
      if self.create {
        let marker : TagFile = match value {
          None => Cache
          Some(bytes) =>
            Named(@utf8.decode(bytes, ignore_bom=false)) catch {
              _ => BytePath(bytes)
            }
        }
        let keep : TagContents = match option {
          "exclude-caches" | "exclude-tag" => Tag
          "exclude-caches-under" | "exclude-tag-under" => Directory
          _ => Neither
        }
        self.tags.push({ operand: self.names.length(), marker, keep, })
      }
    "exclude" | "exclude-from" => {
      let raw = value.unwrap()
      let set = @fswalk.Exclusions::new()
      if option == "exclude" {
        set.add(
          raw,
          insensitive=options.insensitive,
          wildcards=options.wildcards != Disabled,
          match_slash=options.match_slash,
        )
      } else {
        self.read_exclusions(set, raw)
      }
      self.rules.push(@ustar.PathPattern::from_exclusions(set, options))
    }
    _ => return
  }
  if self.create {
    let display = if option == "directory" { "-C" } else { "--" + option }
    self.trailing.push(
      if value is Some(raw) {
        display + " " + @quoting.locale_word(@utf8.decode_lossy(raw))
      } else {
        display
      },
    )
  }
}
