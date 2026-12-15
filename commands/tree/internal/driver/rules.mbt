///|
/// Explicit files and GIT_DIR apply to every operand. A local file only
/// extends the branch rooted at the directory that supplied it.
async fn rule_file(
  path : String,
  kind : @pattern.RuleFile,
  directory~ : Bool,
  parents~ : Bool = false,
) -> String? noraise {
  let file = match kind {
    Ignore => ".gitignore"
    Info => ".info"
  }
  let mut dir = path
  if !directory {
    let entry = @fs.kind(path, follow_symlink=true) catch { _ => return None }
    match entry {
      Regular => return Some(@fs.read_file(path).text()) catch { _ => None }
      Directory => ()
      _ => return None
    }
  }
  while true {
    let candidate = join_path(dir, file)
    let content = try {
      // Opening a named pipe in place of a rules file could block the walk.
      if @fs.kind(candidate, follow_symlink=true) is Regular {
        Some(@fs.read_file(candidate).text())
      } else {
        None
      }
    } catch {
      _ => None
    }
    if content is Some(_) || !parents {
      return content
    }
    let current = @fs.realpath(dir) catch { _ => return None }
    let parent = @fsops.dirname(current)
    if parent == current {
      return None
    }
    dir = parent
  }
  None
}

///|
async fn TreeOptions::initial_rules(
  self : TreeOptions,
) -> @pattern.Rules raise TreeError {
  let mut rules = @pattern.Rules::new(ignore_case=self.ignore_case)
  for (kind, path) in self.rule_files {
    guard rule_file(path, kind, directory=false) is Some(content) else {
      raise TreeError(
        match kind {
          Ignore => "Could not load gitignore file"
          Info => "Could not load infofile"
        },
      )
    }
    if (kind is Ignore && self.gitignore) || (kind is Info && self.info) {
      rules = rules.with_file(kind, path, content)
    }
  }
  if self.gitignore && @env.get_env_var("GIT_DIR") is Some(dir) {
    let path = join_path(dir, "info/exclude")
    if rule_file(path, Ignore, directory=false) is Some(content) {
      rules = rules.with_file(Ignore, path, content)
    }
  }
  if self.info {
    let path = "/usr/share/finfo/global_info"
    if rule_file(path, Info, directory=false) is Some(content) {
      rules = rules.with_file(Info, path, content)
    }
  }
  rules
}

///|
async fn TreeOptions::directory_rules(
  self : TreeOptions,
  rules : @pattern.Rules,
  path : String,
  root~ : Bool,
) -> @pattern.Rules noraise {
  let mut current = rules
  if self.gitignore &&
    rule_file(path, Ignore, directory=true, parents=root) is Some(content) {
    current = current.with_file(Ignore, path, content)
  }
  if self.info &&
    rule_file(path, Info, directory=true, parents=root) is Some(content) {
    current = current.with_file(Info, path, content)
  }
  current
}
