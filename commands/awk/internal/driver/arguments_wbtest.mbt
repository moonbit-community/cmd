///|
test "Record separator names are distinguished from output separators" {
  assert_true(
    input_features("{ORS = \"!\"; print}")
    is { separator: false, main_getline: false, redirect_stdin: false, },
  )
  assert_true(
    input_features("{print RT}")
    is { separator: true, main_getline: false, redirect_stdin: false, },
  )
  assert_true(
    input_features("BEGIN {RS=\":\"}")
    is { separator: true, main_getline: false, redirect_stdin: false, },
  )
}

///|
test "Named getline leaves the main input available for streaming" {
  assert_true(
    input_features("{getline x < \"names\"}")
    is { separator: false, main_getline: false, redirect_stdin: false, },
  )
  assert_true(
    input_features("{getline < \"/dev/stdin\"}")
    is { separator: false, main_getline: false, redirect_stdin: true, },
  )
  assert_true(
    input_features("{getline x < path}")
    is { separator: false, main_getline: false, redirect_stdin: true, },
  )
  assert_true(
    input_features("{getline x}")
    is { separator: false, main_getline: true, redirect_stdin: false, },
  )
}

///|
test "Command line assignment names are ASCII identifiers" {
  assert_eq(assignment("_a2=x=y"), Some(("_a2", "x=y")))
  assert_eq(assignment("2a=x"), None)
  assert_eq(assignment("x-y=4"), None)
}
