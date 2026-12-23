///|
async test "fatal conditional expansion identifies the makefile and line" {
  let database = test_database()
  try
    parse_makefile(
      "X = value\nifeq ($(error $(X)),)\nendif\n", database, "extra.mk", 0,
    )
  catch {
    FatalExpansion(message) =>
      assert_eq(message, "extra.mk:2: *** value.  Stop.")
    err => raise err
  } noraise {
    _ => fail("missing fatal diagnostic")
  }
}

///|
async test "unsupported lazy functions reject before expanding side-effect arguments" {
  let root = @fs.tmpdir(prefix="make-function-boundary-")
  defer @fs.remove(root, recursive=true)
  for name in ["eval", "file"] {
    try
      expand(
        "$(" + name + " yes,$(shell printf wrong >marker))",
        {},
        {},
        0,
        cwd=root,
      )
    catch {
      MakeError(message) =>
        assert_true(message.contains("outside the supported make profile"))
      error => raise error
    } noraise {
      _ => fail("unsupported GNU function was accepted")
    }
    assert_false(@fs.exists(root + "/marker"))
  }
  assert_eq(expand("$(unknown plain name)", {}, {}, 0), "")
  assert_eq(
    expand(
      "$(if)",
      { "if": { value: "variable", immediate: true, origin: File, } },
      {},
      0,
    ),
    "variable",
  )
  for space in [" ", "\t", "\r", "\n", "\u000b", "\u000c"] {
    assert_eq(
      expand(
        "$(if" + space + "yes,ok,$(shell printf wrong >marker))",
        {},
        {},
        0,
        cwd=root,
      ),
      "ok",
    )
    assert_false(@fs.exists(root + "/marker"))
    assert_eq(expand("$(shell" + space + "printf ok)", {}, {}, 0), "ok")
  }
}

///|
async test "explicit shell selectors and special rules fail instead of running another profile" {
  for
    source in [
      "SHELL=/not-an-interpreter\nall:\n\t@printf wrong\n", ".SHELLFLAGS=-e -c\nall:\n\t@false; printf wrong\n",
      "all::\n\t@printf wrong\n", "a b &:\n\t@printf wrong\n", "all: .WAIT\n", "lib.a(member):\n\t@printf wrong\n",
      "all: VALUE=wrong\n\t@printf wrong\n",
    ] {
    let database = test_database()
    try parse_makefile(source, database, ".", 0) catch {
      MakeError(_) => ()
      error => raise error
    } noraise {
      _ => fail("unsupported control was accepted: " + source)
    }
  }
  let database = test_database()
  parse_makefile("SHELL=/bin/sh\n.SHELLFLAGS=-c\nall:\n", database, ".", 0)
}

///|
async test "inline recipes retain hash bytes and delimit only outside complete expansions" {
  let database = test_database()
  parse_makefile("all: ; @printf '%s' '#literal'\n", database, ".", 0)
  assert_eq(database.rules["all"].recipes.map(recipe => recipe.text), [
    " @printf '%s' '#literal'",
  ])
  let database = test_database()
  parse_makefile(
    "all: $(shell (printf old); printf ' new'); @printf '%s' '$+'\n", database, ".",
    0,
  )
  assert_eq(resolve_prerequisites(database.rules["all"], database).normal, [
    "old", "new",
  ])
  assert_eq(database.rules["all"].recipes.map(recipe => recipe.text), [
    " @printf '%s' '$+'",
  ])
  let database = test_database()
  parse_makefile("X=hello\nall: ; @printf '%s' '$(X)=ok'\n", database, ".", 0)
  assert_eq(database.rules["all"].recipes.map(recipe => recipe.text), [
    " @printf '%s' '$(X)=ok'",
  ])
}

///|
async test "rule punctuation inside shell references is not an outer separator" {
  let database = test_database()
  parse_makefile(
    "$(shell printf all; :): $(shell printf old | cat)\n\t@printf '%s' '$+'\n", database,
    ".", 0,
  )
  assert_eq(resolve_prerequisites(database.rules["all"], database).normal, [
    "old",
  ])
  let database = test_database()
  parse_makefile("all: $(shell (printf old); printf '=x')\n", database, ".", 0)
  assert_eq(resolve_prerequisites(database.rules["all"], database).normal, [
    "old=x",
  ])
}
