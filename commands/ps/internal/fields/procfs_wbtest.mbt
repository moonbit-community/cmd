///|
test "process names can contain closing parentheses and status IDs can differ" {
  let stat = "12 (worker) 2) R " + "0 ".repeat(38)
  let users = "Uid:\t11\t12\t13\t14\n"
  let status = "Gid:\t21\t22\t23\t24\n" + users
  let row = parse_row("12", "12", stat, status + "VmRSS:\t  42 kB\n")
  assert_eq(row.command, "worker) 2")
  assert_eq(row.stat[0], "R")
  assert_eq((row.ruid, row.uid, row.rgid, row.gid), ("11", "12", "21", "22"))
  assert_eq(row.rss, "42")
  assert_eq(parse_row("12", "12", stat, status).rss, "0")
  try parse_row("12", "12", stat, users) catch {
    Failure(message) => assert_eq(message, "missing process Gid:")
  } noraise {
    _ => fail("missing group identity accepted")
  }
}

///|
test "process sorting compares numeric keys and preserves equal-key order" {
  let stat = "10 (worker) R " + "0 ".repeat(38)
  let first = parse_row("10", "11", stat, "Uid:\t1\t1\nGid:\t2\t2\n")
  let rows = [first, { ..first, tid: "10", }, { ..first, pid: "2", tid: "2", }]
  let db : Accounts = { cumulative: false, users: {}, groups: {}, }
  assert_eq(sorted(rows, [("pid", false)], db).map(r => r.tid), [
    "2", "11", "10",
  ])
  assert_eq(sorted(rows, [("pid", true), ("tid", false)], db).map(r => r.tid), [
    "10", "11", "2",
  ])
}
