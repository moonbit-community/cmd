///|
priv enum NameSource {
  Files
  FilesFirst
  External
}

///|
fn words(text : StringView) -> Iter[StringView] {
  let mut i = 0
  Iter::Iter(fn() {
    while i < text.length() && text[i] is (' ' | '\t') {
      i += 1
    }
    guard i < text.length() else { return None }
    let start = i
    while i < text.length() && !(text[i] is (' ' | '\t')) {
      i += 1
    }
    Some(text[start:i])
  })
}

///|
fn name_sources(config : String) -> Map[String, NameSource] {
  let result : Map[String, NameSource] = Map([])
  for line in config.split("\n") {
    let entry = line.split("#").next().unwrap()
    guard entry.split_once(":") is Some((name, sources)) else { continue }
    let key = name.trim().to_owned()
    guard key is ("passwd" | "group" | "initgroups") && !result.contains(key) else {
      continue
    }
    result[key] = match words(sources.trim()).take(2).to_array() {
      ["files"] => Files
      ["files", next] if !next.has_prefix("[") => FilesFirst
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
  guard !value.is_empty() else { return None }
  for digit in value.code_units() {
    if !(digit is ('0'..<='9')) {
      return None
    }
  }
  let digits = if value[0] == '0' { value.trim_start(chars="0") } else { value }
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
fn account_fields(line : StringView) -> (StringView, String, StringView)? {
  let line = line.trim_start(chars=" \t")
  guard !line.has_prefix("#") &&
    line.split_once(":") is Some((name, rest)) &&
    !name.is_empty() &&
    rest.split_once(":") is Some((_, rest)) &&
    rest.split_once(":") is Some((raw_id, tail)) &&
    decimal_id(raw_id) is Some(id) else {
    return None
  }
  Some((name, id, tail))
}

///|
fn passwd_entry(line : StringView) -> (StringView, String, String)? {
  guard account_fields(line) is Some((name, uid, rest)) &&
    decimal_id(rest.split(":").next().unwrap()) is Some(gid) else {
    return None
  }
  Some((name, uid, gid))
}

///|
fn group_entry(line : StringView) -> (StringView, String, StringView)? {
  guard account_fields(line) is Some((name, gid, members)) &&
    !members.contains(":") else {
    return None
  }
  Some((name, gid, members))
}

///|
fn Users::parse(text : String) -> Users {
  let users : Users = { by_name: Map([]), by_id: Map([]), }
  for line in text.split("\n") {
    guard passwd_entry(line) is Some((name, uid, gid)) else { continue }
    let user : LocalUser = { name: name.to_owned(), uid, gid, }
    ignore(users.by_name.get_or_init(user.name, () => user))
    ignore(users.by_id.get_or_init(user.uid, () => user))
  }
  users
}

///|
fn Groups::parse(text : String) -> Groups {
  let groups : Groups = { names: Map([]), memberships: Map([]), }
  for line in text.split("\n") {
    guard group_entry(line) is Some((name, gid, members)) else { continue }
    ignore(groups.names.get_or_init(gid, () => name.to_owned()))
    for login in members.split(",") {
      if !login.is_empty() {
        groups.memberships.get_or_init(login.to_owned(), () => []).push(gid)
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
      if seen.insert_and_check(gid) {
        ids.push(gid)
      }
    }
  }
  ids
}

///|
pub(all) enum NameDatabase {
  Passwd
  Group
}

///|
fn NameDatabase::file(self : NameDatabase) -> String {
  match self {
    Passwd => "passwd"
    Group => "group"
  }
}

///|
/// Resolve an ID only if the local file is the authoritative first NSS source.
pub async fn local_names(
  database : NameDatabase,
  ids : Array[String],
) -> Array[String] {
  let name = database.file()
  let config = @fs.read_text("/etc/nsswitch.conf")
  guard name_sources(config).get(name) is Some(Files | FilesFirst) else {
    raise name_service(name)
  }
  resolve_names(database, ids, @fs.read_text("/etc/" + name))
}

///|
/// Current-process queries only need names for the requested IDs.
fn resolve_names(
  database : NameDatabase,
  ids : Array[String],
  text : String,
) -> Array[String] raise {
  let pending = Set::from_array(ids)
  let names : Map[String, String] = Map([])
  for line in text.split("\n") {
    let (name, id) = match database {
      Passwd => {
        guard passwd_entry(line) is Some((name, uid, _)) else { continue }
        (name, uid)
      }
      Group => {
        guard group_entry(line) is Some((name, gid, _)) else { continue }
        (name, gid)
      }
    }
    if pending.remove_and_check(id) {
      names[id] = name.to_owned()
      if pending.is_empty() {
        break
      }
    }
  }
  ids.map(id => {
    names
    .get(id)
    .unwrap_or_else(() => {
      raise Failure::Failure("no local " + database.file() + " entry for " + id)
    })
  })
}
