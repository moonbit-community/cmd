///|
priv struct BuildNode {
  target : String
  rule : Rule?
  dependencies : Dependencies
  needed_by : String?
}

///|
async fn plan_target(
  target : String,
  database : Database,
  visiting : Set[String],
  planned : Set[String],
  order : Array[BuildNode],
  old_files : Set[String],
  needed_by~ : String? = None,
) -> Unit {
  if planned.contains(target) {
    return
  }
  if !visiting.insert_and_check(target) {
    raise MakeError("dependency cycle detected at '\{target}'")
  }
  let rule = match database.rules.get(target) {
    Some(rule) => Some(rule)
    None => {
      let mut matched = None
      for candidate in database.rules.values() {
        if instantiate_pattern(candidate, target) is Some(rule) {
          matched = Some(rule)
          break
        }
      }
      matched
    }
  }
  // -o marks the node finished without visiting its prerequisites. A
  // simultaneous -W still gives its parents a new timestamp for this node.
  let dependencies = match rule {
    Some(rule) if !old_files.contains(target) =>
      resolve_prerequisites(rule, database)
    _ => { normal: [], order_only: [], }
  }
  for dependency in dependencies.normal + dependencies.order_only {
    plan_target(
      dependency,
      database,
      visiting,
      planned,
      order,
      old_files,
      needed_by=Some(target),
    )
  }
  visiting.remove(target)
  planned.insert(target)
  order.push({ target, rule, dependencies, needed_by, })
}

///|
priv enum BuildResult {
  Idle
  Built
  WouldBuild
  Failed
}

///|
async fn execute_target(
  node : BuildNode,
  database : Database,
  settings : Settings,
) -> BuildResult {
  if settings.old_files.contains(node.target) {
    return Idle
  }
  let target_path = path_in(settings.cwd, node.target)
  let target_virtual = settings.new_files.contains(node.target)
  guard node.rule is Some(rule) else {
    if !target_virtual && !@fs.exists(target_path) {
      let parent = match node.needed_by {
        Some(name) => ", needed by '\{name}'"
        None => ""
      }
      let stop = if settings.keep_going { "" } else { "  Stop." }
      raise MakeError(
        "*** No rule to make target '\{node.target}'\{parent}.\{stop}",
      )
    }
    return Idle
  }
  let target_exists = target_virtual || (!rule.phony && @fs.exists(target_path))
  let newer_dependencies : Array[String] = []
  for dependency in node.dependencies.normal {
    let dependency_path = path_in(settings.cwd, dependency)
    let dependency_virtual = settings.new_files.contains(dependency)
    if !target_exists ||
      settings.always_make ||
      (dependency_virtual && !target_virtual) ||
      (
        !dependency_virtual &&
        !settings.old_files.contains(dependency) &&
        (
          database.rules.get(dependency) is Some({ phony: true, .. }) ||
          !@fs.exists(dependency_path) ||
          (
            !target_virtual &&
            newer(dependency_path, target_path, settings.symlink_times)
          )
        )
      ) {
      newer_dependencies.push(dependency)
    }
  }
  let rebuild = settings.always_make ||
    !target_exists ||
    !newer_dependencies.is_empty()
  if !rebuild || rule.recipes.is_empty() {
    return Idle
  }
  if settings.trace {
    let first = rule.recipes[0]
    let reason = if !newer_dependencies.is_empty() {
      "update target '\{node.target}' due to: " + newer_dependencies.join(" ")
    } else if !target_exists {
      "target '\{node.target}' does not exist"
    } else {
      "update target '\{node.target}' due to: target is .PHONY"
    }
    @stdio.stdout.text.write(
      "\{first.source}:\{first.line_number}: \{reason}\n",
    )
  }
  let touch = settings.touch && !settings.dry_run && !settings.question
  let recipes = if database.rules.contains(".ONESHELL") {
    let first = rule.recipes[0]
    [{ ..first, text: rule.recipes.map(r => r.text).join("\n"), }]
  } else {
    rule.recipes
  }
  if !touch || recipes.any(r => r.is_recursive()) {
    let prepared = prepare_recipes(
      rule,
      recipes,
      node.dependencies,
      database,
      settings,
      newer_dependencies,
    )
    for recipe in prepared.commands {
      if recipe.command.trim().is_empty() {
        continue
      }
      if touch && !recipe.recursive {
        continue
      }
      if settings.question && !recipe.recursive {
        return WouldBuild
      }
      let status = run_recipe(recipe, prepared, database, settings)
      if status == 0 {
        continue
      }
      if settings.question && recipe.recursive && status == 1 {
        return WouldBuild
      }
      let message = recipe.origin.failure(node.target, status)
      if !recipe.ignore_error {
        raise MakeError("*** " + message)
      }
      if !settings.silent {
        @stdio.stderr.text.write(
          "\{settings.output.program}: \{message} (ignored)\n",
        )
      }
    }
  }
  // A mixed recipe still needs the target update for its skipped lines.
  if touch && !rule.phony && recipes.any(r => !r.is_recursive()) {
    if target_exists {
      raise MakeError("touching an existing target requires timestamp updates")
    }
    if !settings.silent {
      @stdio.stdout.text.write("touch " + node.target + "\n")
    }
    @fs.write_binary(target_path, b"", create_mode=CreateNew, permission=0o666)
  }
  Built
}

///|
async fn build_targets(
  targets : Array[String],
  database : Database,
  settings : Settings,
  execute~ : async (BuildNode, Database, Settings) -> BuildResult = execute_target,
) -> Int32 {
  let order : Array[BuildNode] = []
  let planned : Set[String] = Set([])
  let visiting : Set[String] = Set([])
  for target in targets {
    plan_target(target, database, visiting, planned, order, settings.old_files)
  }
  let slots = @semaphore.Semaphore(
    if settings.jobs == 0 {
      order.length().max(1)
    } else {
      settings.jobs
    },
  )
  let goals = Set::from_array(targets)
  let mut status = 0
  let mut aborting = false
  @async.with_task_group() <| group => {
    let tasks : Map[String, @async.Task[BuildResult]] = Map([])
    for node in order {
      // Dependencies precede their users in order, and each target is spawned
      // once even when several recipes share it.
      let dependencies = (node.dependencies.normal +
      node.dependencies.order_only).map(name => tasks[name])
      tasks[node.target] = group.spawn(() => {
        let mut updated = false
        for dependency in dependencies {
          match dependency.wait() {
            Failed => return Failed
            WouldBuild => return WouldBuild
            Built => updated = true
            Idle => ()
          }
        }
        let action : async () -> BuildResult = () => {
          if aborting || (status != 0 && !settings.keep_going) {
            return Failed
          }
          let result = execute(node, database, settings) catch {
            ExpansionFailure(_)
            | FatalExpansion(_)
            | RecursiveDefinition(_, _, _) as error => {
              aborting = true
              raise error
            }
            err => {
              // With -q -k, GNU retains the first nonzero result while
              // continuing to diagnose failures on unrelated goals.
              if status == 0 {
                status = 2
              }
              let message = match err {
                MakeError(message) => message
                _ => err.to_string()
              }
              settings.output.enter()
              @stdio.stderr.text.write(
                "\{settings.output.program}: \{message}\n",
              )
              return Failed
            }
          }
          match result {
            WouldBuild if status == 0 => status = 1
            Idle if updated => return Built
            Idle if goals.contains(node.target) &&
              !settings.silent &&
              !settings.question => {
              let message = if node.rule is Some(rule) &&
                !rule.recipes.is_empty() {
                "'\{node.target}' is up to date."
              } else {
                "Nothing to be done for '\{node.target}'."
              }
              settings.output.enter()
              @stdio.stdout.text.write(
                "\{settings.output.program}: \{message}\n",
              )
            }
            _ => ()
          }
          result
        }
        match settings.jobserver {
          Some(server) => server.with_slot(action)
          None => {
            slots.acquire()
            defer slots.release()
            action()
          }
        }
      })
    }
    for task in tasks.values() {
      ignore(task.wait())
    }
  }
  status
}
