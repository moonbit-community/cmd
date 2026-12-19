///|
test "hosts keeps the first matching name and ordered unique addresses" {
  let hosts = "1 node # local\n2\tBox.Example.org Local alt\r\n2 local\n1 local\n"
  assert_eq(resolve(hosts, "LOCAL", "alias"), "Local alt")
  assert_eq(resolve(hosts, "local", "domain"), "Example.org")
  assert_eq(resolve(hosts, "local", "ip-address"), "2 1")
}
