///|
test "tar listings recover UTF-8 bytes and retain escaped ASCII for validation" {
  assert_eq(tar_listing_name("dir/\\350\\277\\234/"), "dir/远/")
  assert_eq(tar_listing_name("dir/\\360\\220\\204\\200"), "dir/𐄀")
  assert_eq(tar_listing_name("dir/\\057name"), "dir/\\057name")
  try tar_listing_name("dir/\\377") catch {
    _ => ()
  } noraise {
    _ => fail("invalid UTF-8 member bytes")
  }
}
