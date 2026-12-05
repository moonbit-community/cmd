///|
priv struct MemberOptions {
  names : Array[@ustar.Operand]
  rules : Array[@ustar.Exclusion]
  recursive : Bool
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
  let mut recursive = true
  let mut index = 0
  for i in 0..<=parsed.operands.length() {
    let last = i == parsed.operands.length()
    let stop = if last { parsed.order.length() } else { positions[i] }
    while index < stop {
      let option = parsed.order[index]
      index += 1
      let value = match option {
        "recursion" => {
          recursive = true
          None
        }
        "no-recursion" => {
          recursive = false
          None
        }
        "exclude-vcs" => {
          rules.push(@ustar.Exclusion::vcs())
          None
        }
        "exclude-backups" => {
          rules.push(@ustar.Exclusion::backups())
          None
        }
        "exclude" => {
          let pattern = patterns.next().unwrap()
          rules.push(@ustar.Exclusion::new([pattern], recursive~))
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
      names.push({
        name: parsed.operands[i],
        recursive,
        exclusions: rules.length(),
      })
    }
  }
  { names, rules, recursive, trailing, }
}
