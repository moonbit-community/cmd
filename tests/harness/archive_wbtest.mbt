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

///|
test "a complete tar observation requires both end blocks" {
  assert_eq(stored_tar_members(Bytes::make(1024, 0)), [])
  try stored_tar_members(Bytes::make(512, 0)) catch {
    _ => ()
  } noraise {
    _ => fail("accepted a single end block")
  }
}
