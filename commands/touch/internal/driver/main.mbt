///|
pub async fn run_main() -> Unit {
  let parsed = @args.parse(@env.args()[1:], option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("touch: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  if parsed.contains("version") {
    @stdio.stdout.text.write("touch \{MODULE_VERSION}\n")
    return
  }
  let files = parsed.operands
  let no_create = parsed.contains("no-create")
  let no_dereference = parsed.contains("no-dereference")
  if files.is_empty() {
    @stdio.stderr.text.write("touch: missing file operand\n")
    @env.exit(1)
    return
  }
  if parsed.contains("access-time") ||
    parsed.contains("modification-time") ||
    parsed.contains("date") ||
    parsed.contains("reference") ||
    parsed.contains("stamp") ||
    parsed.contains("time") {
    @stdio.stderr.text.write(
      "touch: selecting or setting timestamps is unavailable in the portable filesystem API\n",
    )
    @env.exit(1)
    return
  }
  let mut failed = false
  for path in files {
    let exists = try @fs.kind(path, follow_symlink=!no_dereference) catch {
      @os_error.OsError(NotFound, ..) => false
      err => {
        @stdio.stderr.text.write("touch: cannot inspect '\{path}': \{err}\n")
        failed = true
        continue
      }
    } noraise {
      _ => true
    }
    if !exists && no_create {
      continue
    }
    if !exists && no_dereference {
      @stdio.stderr.text.write(
        "touch: setting times of '\{path}': No such file or directory\n",
      )
      failed = true
      continue
    }
    if !exists {
      let file = @fs.open(
        path,
        mode=WriteOnly,
        create_mode=CreateNew,
        permission=0o666,
      ) catch {
        err => {
          @stdio.stderr.text.write("touch: cannot create '\{path}': \{err}\n")
          failed = true
          continue
        }
      }
      file.close()
    } else {
      @stdio.stderr.text.write(
        "touch: cannot update '\{path}': timestamp setters are unavailable in moonbitlang/async\n",
      )
      failed = true
    }
  }
  if failed {
    @env.exit(1)
  }
}
