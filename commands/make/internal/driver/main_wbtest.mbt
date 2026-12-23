///|
fn test_database(variables~ : Map[String, Variable] = {}) -> Database {
  {
    original: @process.default_environment(),
    cwd: ".",
    variables,
    environment_overrides: false,
    exported: ExportPolicy::new([]),
    rules: Map([]),
    default_target: None,
    secondary_expansion: false,
    private_names: Set([]),
    invocation_level: 0,
    serial_children: false,
    warn_undefined: false,
  }
}

///|
fn test_settings(
  jobs~ : Int32 = 1,
  silent~ : Bool = false,
  keep_going~ : Bool = false,
) -> Settings {
  {
    cwd: ".",
    jobs,
    jobserver: None,
    expansion_lock: @async.Mutex(),
    silent,
    dry_run: false,
    always_make: false,
    keep_going,
    old_files: Set([]),
    new_files: Set([]),
    ignore_errors: false,
    question: false,
    trace: false,
    touch: false,
    symlink_times: false,
    output: MakeOutput::new(".", 0, false),
  }
}

///|
test "MAKEFLAGS applies the last keep-going and silent setting" {
  let settings = test_settings()
  let stop = apply_makefile_flags(settings, [
    "-k", "--stop", "--quiet", "--no-silent",
  ])
  assert_false(stop.keep_going)
  assert_false(stop.silent)
  let keep = apply_makefile_flags(stop, [
    "-S", "--keep-going", "--no-silent", "-s",
  ])
  assert_true(keep.keep_going)
  assert_true(keep.silent)
}

///|
async test "shell expansion keeps status newline rules and immediate assignment" {
  let variables : Map[String, Variable] = Map([])
  assert_eq(expand("$(shell printf 'a\\nb\\n\\n')", variables, {}, 0), "a b")
  assert_eq(expand("$(shell false)", variables, {}, 0), "")
  assert_eq(expand("$(.SHELLSTATUS)", variables, {}, 0), "1")
  let database = test_database(variables~)
  parse_makefile(
    "X := $(shell printf first)\nX += $(shell printf second)\n", database, ".", 0,
  )
  assert_eq(expand("$(X)", variables, {}, 0), "first second")
  parse_makefile(
    "export EXPORTED = yes\nLOCAL = hidden\nOBSERVED := $(shell printf '%s|%s' \"$$EXPORTED\" \"$$LOCAL\")\n",
    database, ".", 0,
  )
  assert_eq(expand("$(OBSERVED)", variables, {}, 0), "yes|")
  let environment = command_environment(database)
  assert_eq(environment.get("EXPORTED"), Some("yes"))
  assert_eq(environment.get("LOCAL"), None)
  parse_makefile(
    "unexport EXPORTED\nHIDDEN := $(shell printf '%s' \"$$EXPORTED\")\n", database,
    ".", 0,
  )
  assert_eq(expand("$(HIDDEN)", variables, {}, 0), "")
}

///|
async test "parallel scheduler deduplicates dependencies and propagates failures" {
  let database = test_database()
  parse_makefile(
    ".PHONY: all shared left right\nall: left right\nleft: shared\nright: shared\nshared:\n",
    database, ".", 0,
  )
  let settings = test_settings(jobs=2, silent=true)
  let ready = @semaphore.Semaphore(2)
  let ack = @semaphore.Semaphore(2)
  ready.acquire()
  ready.acquire()
  ack.acquire()
  ack.acquire()
  let events : Array[String] = []
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let build = group.spawn(() => {
        build_targets(["all"], database, settings, execute=(node, _, _) => {
          events.push(node.target)
          if node.target == "left" || node.target == "right" {
            ready.release()
            ack.acquire()
            events.push(node.target + "-done")
          }
          Built
        })
      })
      ready.acquire()
      ready.acquire()
      assert_eq(events[0], "shared")
      assert_eq(events.length(), 3)
      assert_true(events.contains("left"))
      assert_true(events.contains("right"))
      ack.release()
      ack.release()
      assert_eq(build.wait(), 0)
      assert_eq(events.filter(event => event == "shared").length(), 1)
      assert_eq(events.last(), Some("all"))
    })
  })
  parse_makefile("broken:\nafter: broken\nindependent:\n", database, ".", 0)
  for keep_going in [false, true] {
    let visited : Array[String] = []
    let status = build_targets(
      ["after", "independent"],
      database,
      { ..settings, jobs: 1, keep_going, },
      execute=(node, _, _) => {
        visited.push(node.target)
        if node.target == "broken" {
          raise MakeError("fixture failure")
        }
        Built
      },
    )
    assert_eq(status, 2)
    assert_false(visited.contains("after"))
    assert_eq(visited.contains("independent"), keep_going)
  }
}

///|
async test "fatal expansion prevents queued targets even with keep going" {
  let database = test_database()
  parse_makefile("first:\nsecond:\nthird:\n", database, ".", 0)
  let settings = test_settings(silent=true, keep_going=true)
  let visited : Array[String] = []
  try
    build_targets(["first", "second", "third"], database, settings, execute=(
      node,
      _,
      _,
    ) => {
      visited.push(node.target)
      raise ExpansionFailure("fixture expansion failure")
    })
  catch {
    ExpansionFailure(message) => assert_eq(message, "fixture expansion failure")
    error => raise error
  } noraise {
    _ => fail("fatal expansion was reported as success")
  }
  assert_eq(visited, ["first"])
}

///|
async test "make parser expands variables and merges rule dependencies" {
  let database = test_database()
  parse_makefile(
    "NAME = output\n$(NAME): first\n$(NAME): second\n\tprintf $@:$<:$^\n", database,
    ".", 0,
  )
  debug_inspect(database.default_target, content="Some(\"output\")")
  guard database.rules.get("output") is Some(rule) else {
    fail("missing parsed rule")
  }
  debug_inspect(rule.dependencies, content="[\"first\", \"second\"]")
  debug_inspect(
    rule.recipes.map(recipe => recipe.text),
    content="[\"printf $@:$<:$^\"]",
  )
}

///|
async test "make parser marks phony targets declared before their rule" {
  let database = test_database()
  parse_makefile(".PHONY: clean\nclean:\n\techo clean\n", database, ".", 0)
  guard database.rules.get("clean") is Some(rule) else {
    fail("missing phony rule")
  }
  assert_true(rule.phony)
  debug_inspect(
    rule.recipes.map(recipe => recipe.text),
    content="[\"echo clean\"]",
  )
}

///|
async test "make conditionals select one rule and pattern dependencies use stems" {
  let database = test_database()
  parse_makefile(
    "MODE = yes\nifeq ($(MODE),yes)\nall: ready\n\techo yes\nelse\nall:\n\techo no\nendif\n%.o: %.c\n\techo $* $<\nfoo.o: %.o: %.c\n\techo $*\n",
    database, ".", 0,
  )
  guard database.rules.get("all") is Some(all) else {
    fail("missing conditional rule")
  }
  assert_eq(all.dependencies, ["ready"])
  guard database.rules.get("%.o") is Some(pattern) else {
    fail("missing pattern rule")
  }
  assert_eq(pattern.dependencies, ["%.c"])
  guard database.rules.get("foo.o") is Some(static_pattern) else {
    fail("missing static pattern rule")
  }
  assert_eq(static_pattern.dependencies, ["foo.c"])
  assert_eq(static_pattern.stem, Some("foo"))
}

///|
test "job counts are positive decimal integers" {
  assert_eq(job_count("02"), Some(2))
  assert_eq(job_count("0"), None)
  assert_eq(job_count("all"), None)
  assert_eq(job_count("0x2"), None)
}

///|
async test "a second else at the same nesting depth is rejected" {
  try
    parse_makefile("ifeq (1,1)\nelse\nelse\nendif\n", test_database(), ".", 0)
  catch {
    MakeError(message) => assert_true(message.contains("else"))
    error => raise error
  } noraise {
    _ => fail("accepted a duplicate else")
  }
}
