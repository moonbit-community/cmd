///|
priv struct MemberOptions {
  names : Array[@ustar.Operand]
  rules : Array[@ustar.PathPattern]
  options : @ustar.MatchOptions
  trailing : Array[String]
  fatal : Bytes?
}

///|
async fn member_options(
  parsed : @cli.ParsedArgs,
  positions : ArrayView[Int32],
  create~ : Bool,
  quoting~ : NameQuoting,
) -> MemberOptions {
  let names : Array[@ustar.Operand] = []
  let rules = []
  let trailing = []
  let patterns = parsed.values("exclude").iter()
  let pattern_files = parsed.values("exclude-from").iter()
  let added = parsed.values("add-file").iter()
  let directories = parsed.values("directory").iter()
  let mut directory = if create && parsed.contains("directory") {
    @fs.realpath(".")
  } else {
    ""
  }
  let mut options = @ustar.default_options
  let mut unquote = true
  let mut index = 0
  for i in 0..<=parsed.operands.length() {
    let last = i == parsed.operands.length()
    let stop = if last { parsed.order.length() } else { positions[i] }
    while index < stop {
      let option = parsed.order[index]
      index += 1
      let value = match option {
        "add-file" => {
          names.push(
            @ustar.Operand::new(
              added.next().unwrap(),
              options,
              rules.length(),
              unquote~,
              directory~,
            ),
          )
          trailing.clear()
          continue
        }
        "unquote" | "no-unquote" => {
          unquote = option == "unquote"
          None
        }
        "directory" if create => {
          let arg = directories.next().unwrap()
          let source = if arg.is_empty() || @path.Path(arg).is_absolute() {
            arg
          } else {
            directory + "/" + arg
          }
          let failure = try {
            if arg.is_empty() {
              Some("No such file or directory")
            } else if @fs.kind(source, follow_symlink=true) is Directory {
              directory = @fs.realpath(source)
              None
            } else {
              Some("Not a directory")
            }
          } catch {
            @os_error.OsError(NotFound, ..) => Some("No such file or directory")
            @os_error.OsError(NotDirectory, ..) => Some("Not a directory")
            @os_error.OsError(AccessDenied, ..) => Some("Permission denied")
            error => Some(error.to_string())
          }
          if failure is Some(reason) {
            let fatal = quoting.name(@utf8.encode(arg), colon=true) +
              @utf8.encode(
                ": Cannot open: " +
                reason +
                "\ntar: Error is not recoverable: exiting now",
              )
            return { names, rules, options, trailing: [], fatal: Some(fatal), }
          }
          Some(arg)
        }
        "recursion" | "no-recursion" => {
          options = { ..options, recursive: option == "recursion", }
          None
        }
        "anchored" | "no-anchored" => {
          options = { ..options, anchored: Some(option == "anchored"), }
          None
        }
        "ignore-case" | "no-ignore-case" => {
          options = { ..options, insensitive: option == "ignore-case", }
          None
        }
        "wildcards" | "no-wildcards" => {
          options = {
            ..options,
            wildcards: if option == "wildcards" {
              Enabled
            } else {
              Disabled
            },
          }
          None
        }
        "wildcards-match-slash" | "no-wildcards-match-slash" => {
          options = {
            ..options,
            match_slash: option == "wildcards-match-slash",
          }
          None
        }
        "exclude-vcs" => {
          rules.push(@ustar.PathPattern::vcs())
          None
        }
        "exclude-backups" => {
          rules.push(@ustar.PathPattern::backups())
          None
        }
        "exclude" => {
          let pattern = patterns.next().unwrap()
          rules.push(@ustar.PathPattern::exclude([pattern], options))
          Some(pattern)
        }
        "exclude-from" => {
          let path = pattern_files.next().unwrap()
          let nameset = @fswalk.Exclusions::new()
          nameset.read_file(
            path,
            insensitive=options.insensitive,
            wildcards=options.wildcards != Disabled,
            match_slash=options.match_slash,
          ) catch {
            @fswalk.ExcludeFileError(reason) => {
              let fatal = quoting.name(@utf8.encode(path), colon=true) +
                @utf8.encode(
                  ": " + reason + "\ntar: Error is not recoverable: exiting now",
                )
              return {
                names,
                rules,
                options,
                trailing: [],
                fatal: Some(fatal),
              }
            }
          }
          rules.push(@ustar.PathPattern::from_exclusions(nameset, options))
          Some(path)
        }
        _ => continue
      }
      if create && last && !names.is_empty() {
        trailing.push(
          (if option == "directory" { "-C" } else { "--" + option }) +
          (if value is Some(pattern) {
            " " + @quoting.locale_word(pattern)
          } else {
            ""
          }),
        )
      }
    }
    if !last {
      names.push(
        @ustar.Operand::new(
          parsed.operands[i],
          options,
          rules.length(),
          unquote~,
          directory~,
        ),
      )
    }
  }
  { names, rules, options, trailing, fatal: None, }
}
