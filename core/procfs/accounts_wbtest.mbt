///|
fn accounts_fixture(config : String) -> LocalAccounts {
  let accounts = LocalAccounts::from_config(config)
  accounts.users = Some(
    Users::parse(
      "alice:x:42:8:Alice:/home/alice:/bin/sh\nalias:x:42:9::/:/bin/sh\n007:x:50:6::/:/bin/sh\nbob:x:7:6::/:/bin/sh\n",
    ),
  )
  accounts.groups = Some(
    Groups::parse(
      "staff:x:8:\nwheel:x:9:alice,alias\nadmin:x:10:alice,alice\nalias-admin:x:10:alias\nother:x:11:bob\n",
    ),
  )
  accounts
}

///|
async test "NSS user lookup distinguishes login names, decimal uids and forced numeric operands" {
  let accounts = accounts_fixture("passwd: files\ngroup:\tfiles # local only\n")
  assert_eq(accounts.user("007", numeric=true).unwrap().name, "007")
  assert_eq(accounts.user("+007", numeric=true).unwrap().name, "bob")
  assert_eq(accounts.user(" +042", numeric=true).unwrap().name, "alice")
  assert_eq(accounts.user("042", numeric=true).unwrap().uid, "42")
  assert_eq(accounts.user("alias").unwrap().gid, "9")
  assert_eq(accounts.user_name("42"), Some("alice"))
  assert_true(accounts.user("+007") is None)
  for
    operand in [
      "", "-1", "42 ", "+", "++42", "4294967295", "4294967296", "alice:users",
    ] {
    assert_true(accounts.user(operand, numeric=true) is None)
  }
}

///|
async test "named memberships preserve the primary group and remove duplicates" {
  let accounts = accounts_fixture("passwd: files\ngroup: files\n")
  let alice = accounts.user("alice").unwrap()
  let second_login = accounts.user("alias").unwrap()
  assert_eq(accounts.group_ids(alice), ["8", "9", "10"])
  assert_eq(accounts.group_ids(second_login), ["9", "8", "10"])
  assert_eq(accounts.group_ids(second_login, include_login_gid=false), [
    "8", "9", "10",
  ])
  assert_eq(accounts.group_name("10"), Some("admin"))
  assert_true(accounts.group_name("100") is None)
}

///|
async test "external NSS entries leave only authoritative results available" {
  let accounts = accounts_fixture("passwd: files ldap\ngroup: files ldap\n")
  let alice = accounts.user("alice").unwrap()
  assert_eq(accounts.user("+042", numeric=true).unwrap().name, "alice")
  let missing = try {
    ignore(accounts.user("42", numeric=true))
    ""
  } catch {
    Failure(message) => message
    err => raise err
  }
  assert_eq(
    missing, "cannot resolve passwd through the configured name service",
  )
  let groups = try {
    ignore(accounts.group_ids(alice))
    ""
  } catch {
    Failure(message) => message
    err => raise err
  }
  assert_eq(
    groups, "cannot enumerate supplementary groups through the configured name service",
  )
  let explicit = accounts_fixture(
    "passwd: files\ngroup: files ldap\ninitgroups: files\n",
  )
  assert_eq(explicit.group_ids(alice), ["8", "9", "10"])
  for config in ["passwd: ldap files", "passwd: files [SUCCESS=continue] ldap"] {
    let guarded = accounts_fixture(config)
    let error = try {
      ignore(guarded.user("alice"))
      ""
    } catch {
      Failure(message) => message
      err => raise err
    }
    assert_eq(
      error, "cannot resolve passwd through the configured name service",
    )
  }
}

///|
test "current and named lookups use the first valid decimal account record" {
  let passwd = "#old:x:7:4:\nbad:x:7:oops:\nalice:x:007:008:\nalias:x:7:9:\nbob:x:8:9:\n"
  let group = "#old:x:8:alice\nstaff:x:008:alice\nother:x:8:bob\n"
  assert_eq(resolve_names(Passwd, ["8", "7", "7"], passwd), [
    "bob", "alice", "alice",
  ])
  assert_eq(Users::parse(passwd).by_id["7"].name, "alice")
  assert_eq(resolve_names(Group, ["8"], group), ["staff"])
  let groups = Groups::parse(group)
  assert_eq(groups.names["8"], "staff")
  assert_eq(groups.memberships["alice"], ["8"])
  try resolve_names(Passwd, ["7", "9"], passwd) catch {
    Failure(message) => assert_eq(message, "no local passwd entry for 9")
    error => raise error
  } noraise {
    _ => fail("a missing ID must not return a partial name list")
  }
}

///|
test "process IDs and groups come from one complete status record" {
  let ids = parse_credentials(
    "Name:\ttest\nGroups:\t8 9 10 7 \nGid:\t7\t8\t8\t8\nUid: 3 4 4 4\n",
  )
  assert_eq([ids.real_uid, ids.effective_uid], ["3", "4"])
  assert_eq([ids.real_gid, ids.effective_gid], ["7", "8"])
  assert_eq(ids.groups, ["7", "8", "9", "10"])
  let status = "Uid:\t3 3 3 3\nGid:\t7 7 7 7\n"
  assert_eq(parse_credentials(status + "Groups:\n").groups, ["7"])
  for
    broken in [
      status,
      status + "Groups: 8 invalid\n",
      "Uid: 1 2\nGid: 4 4 4 4\nGroups:\n",
      "Uid: 1 2 3 4\nGid: 2 4294967296 3 4\nGroups:\n",
    ] {
    try parse_credentials(broken) catch {
      Failure(_) => ()
      error => raise error
    } noraise {
      _ => fail("accepted incomplete or invalid credentials")
    }
  }
}
