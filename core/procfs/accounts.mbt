///|
priv enum NameSource {
  Files
  FilesFirst
  External
}

///|
fn name_sources(config : String) -> Map[String, NameSource] {
  let result : Map[String, NameSource] = Map([])
  for line in config.split("\n") {
    let entry = line.split("#").next().unwrap().trim()
    guard entry.split(":").to_array() is [raw_name, sources] else { continue }
    let key = raw_name.trim().to_owned()
    guard key is ("passwd" | "group" | "initgroups") && !result.contains(key) else {
      continue
    }
    let words = sources
      .trim()
      .split(" ")
      .flat_map(s => s.split("\t"))
      .filter(s => !s.is_empty())
      .to_array()
    result[key] = match words {
      ["files"] => Files
      ["files", next, ..] if !next.has_prefix("[") => FilesFirst
      _ => External
    }
  }
  result
}

///|
pub struct LocalUser {
  name : String
  uid : String
  gid : String
}

///|
priv struct Users {
  by_name : Map[String, LocalUser]
  by_id : Map[String, LocalUser]
}

///|
priv struct Groups {
  names : Map[String, String]
  memberships : Map[String, Array[String]]
}

///|
pub struct LocalAccounts {
  priv passwd_source : NameSource
  priv group_source : NameSource
  priv initgroups_source : NameSource
  priv mut users : Users?
  priv mut groups : Groups?
}

///|
fn LocalAccounts::from_config(config : String) -> LocalAccounts {
  let sources = name_sources(config)
  let group_source = sources.get("group").unwrap_or(External)
  {
    passwd_source: sources.get("passwd").unwrap_or(External),
    group_source,
    initgroups_source: sources.get("initgroups").unwrap_or(group_source),
    users: None,
    groups: None,
  }
}

///|
/// Read the process's NSS configuration once. Account files are loaded on first use.
pub async fn LocalAccounts::open() -> LocalAccounts {
  guard @async.platform is Linux else {
    raise Failure::Failure("named user lookup requires Linux account databases")
  }
  LocalAccounts::from_config(@fs.read_text("/etc/nsswitch.conf"))
}

///|
fn decimal_id(value : StringView) -> String? {
  guard !value.is_empty() && value.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  let digits = value.trim_start(chars="0")
  if digits.is_empty() {
    return Some("0")
  }
  guard digits.length() < 10 ||
    (digits.length() == 10 && digits <= "4294967295") else {
    return None
  }
  Some(digits.to_owned())
}

///|
fn Users::parse(text : String) -> Users {
  let users : Users = { by_name: Map([]), by_id: Map([]), }
  for line in text.split("\n") {
    guard line.split(":").to_array() is [login, _, uid, gid, ..] &&
      !login.is_empty() &&
      decimal_id(uid) is Some(uid) &&
      decimal_id(gid) is Some(gid) else {
      continue
    }
    let user : LocalUser = { name: login.to_owned(), uid, gid, }
    if !users.by_name.contains(user.name) {
      users.by_name[user.name] = user
    }
    if !users.by_id.contains(uid) {
      users.by_id[uid] = user
    }
  }
  users
}

///|
fn Groups::parse(text : String) -> Groups {
  let groups : Groups = { names: Map([]), memberships: Map([]), }
  for line in text.split("\n") {
    guard line.split(":").to_array() is [name, _, gid, members] &&
      !name.is_empty() &&
      decimal_id(gid) is Some(gid) else {
      continue
    }
    if !groups.names.contains(gid) {
      groups.names[gid] = name.to_owned()
    }
    for login in members.split(",") {
      if login.is_empty() {
        continue
      }
      let login = login.to_owned()
      match groups.memberships.get(login) {
        Some(ids) => ids.push(gid)
        None => groups.memberships[login] = [gid]
      }
    }
  }
  groups
}

///|
async fn LocalAccounts::load_users(self : LocalAccounts) -> Users {
  if self.users is Some(users) {
    return users
  }
  let users = Users::parse(@fs.read_text("/etc/passwd"))
  self.users = Some(users)
  users
}

///|
async fn LocalAccounts::load_groups(self : LocalAccounts) -> Groups {
  if self.groups is Some(groups) {
    return groups
  }
  let groups = Groups::parse(@fs.read_text("/etc/group"))
  self.groups = Some(groups)
  groups
}

///|
fn name_service(database : String) -> Failure {
  Failure::Failure(
    "cannot resolve " + database + " through the configured name service",
  )
}

///|
/// Resolve a login, or a GNU id numeric operand when requested. A leading plus
/// skips the name lookup. An unresolved name may still belong to a later NSS source.
pub async fn LocalAccounts::user(
  self : LocalAccounts,
  operand : String,
  numeric~ : Bool = false,
) -> LocalUser? {
  if operand.is_empty() {
    return None
  }
  if self.passwd_source is External {
    raise name_service("passwd")
  }
  let users = self.load_users()
  if !numeric || !operand.has_prefix("+") {
    if users.by_name.get(operand) is Some(user) {
      return Some(user)
    }
    if self.passwd_source is FilesFirst {
      raise name_service("passwd")
    }
  }
  if numeric {
    let digits = operand.trim_start(chars=" \t\n\r\u000b\u000c")
    let digits = digits.strip_prefix("+").unwrap_or(digits)
    if decimal_id(digits) is Some(id) && id != "4294967295" {
      if users.by_id.get(id) is Some(user) {
        return Some(user)
      }
      if self.passwd_source is FilesFirst {
        raise name_service("passwd")
      }
    }
  }
  None
}

///|
/// Return the name GNU obtains from the first matching local entry for the UID.
pub async fn LocalAccounts::user_name(
  self : LocalAccounts,
  uid : String,
) -> String? {
  if self.passwd_source is External {
    raise name_service("passwd")
  }
  if self.load_users().by_id.get(uid) is Some(user) {
    return Some(user.name)
  }
  if self.passwd_source is FilesFirst {
    raise name_service("passwd")
  }
  None
}

///|
pub async fn LocalAccounts::group_name(
  self : LocalAccounts,
  gid : String,
) -> String? {
  if self.group_source is External {
    raise name_service("group")
  }
  if self.load_groups().names.get(gid) is Some(name) {
    return Some(name)
  }
  if self.group_source is FilesFirst {
    raise name_service("group")
  }
  None
}

///|
/// Supplementary memberships can include results from every initgroups provider.
pub async fn LocalAccounts::group_ids(
  self : LocalAccounts,
  user : LocalUser,
  include_login_gid~ : Bool = true,
) -> Array[String] {
  guard self.initgroups_source is Files else {
    raise Failure::Failure(
      "cannot enumerate supplementary groups through the configured name service",
    )
  }
  let primary = self.load_users().by_id
    .get(user.uid)
    .map(u => u.gid)
    .unwrap_or(user.gid)
  let ids = if include_login_gid && primary != user.gid {
    [user.gid, primary]
  } else {
    [primary]
  }
  let seen = Set::from_array(ids)
  if self.load_groups().memberships.get(user.name) is Some(groups) {
    for gid in groups {
      if !seen.contains(gid) {
        seen.insert(gid)
        ids.push(gid)
      }
    }
  }
  ids
}
