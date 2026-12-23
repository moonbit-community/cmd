///|
// Adapted from MoonJQ 0.2.0 for local ownership and current syntax.
// See ../../THIRD_PARTY_NOTICES.md for source and license information.

///|
/// Corner case tests for nested transformations

///|
test "corner: deeply nested object modification" {
  assert_eq(
    coverage_eval(".a.b.c.d = 99", "{\"a\":{\"b\":{\"c\":{\"d\":1}}}}"),
    [{ "a": { "b": { "c": { "d": 99 } } } }],
  )
}

///|
test "corner: creating nested structure" {
  assert_eq(coverage_eval(".a.b.c = 42", "{}"), [{ "a": { "b": { "c": 42 } } }])
}

///|
test "corner: array within object modification" {
  assert_eq(
    coverage_eval(
      ".items[1].value = 99", "{\"items\":[{\"value\":1},{\"value\":2}]}",
    ),
    [{ "items": [{ "value": 1 }, { "value": 99 }] }],
  )
}
