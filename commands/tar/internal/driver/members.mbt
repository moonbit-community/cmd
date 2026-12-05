///|
priv struct MemberOptions {
  names : Array[@ustar.Operand]
  rules : Array[@ustar.PathPattern]
  options : @ustar.MatchOptions
  trailing : Array[String]
}

///|
fn member_options(
  parsed : @cli.ParsedArgs,
  positions : ArrayView[Int32],
  create~ : Bool,
) -> MemberOptions {
  let names : Array[@ustar.Operand] = []
  let rules = []
  let trailing = []
  let patterns = parsed.values("exclude").iter()
  let added = parsed.values("add-file").iter()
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
            ),
          )
          trailing.clear()
          continue
        }
        "unquote" | "no-unquote" => {
          unquote = option == "unquote"
          None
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
        _ => continue
      }
      if create && last && !names.is_empty() {
        trailing.push(
          "--" +
          option +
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
        ),
      )
    }
  }
  { names, rules, options, trailing, }
}
