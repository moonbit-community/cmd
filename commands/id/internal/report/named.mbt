///|
pub(all) enum OutputMode {
  Full
  User
  Group
  Groups
}

///|
fn label(id : String, name : String?) -> String {
  match name {
    Some(name) => id + "(" + name + ")"
    None => id
  }
}

///|
pub async fn named(
  accounts : @procfs.LocalAccounts,
  user : @procfs.LocalUser,
  mode : OutputMode,
  names~ : Bool,
) -> (Array[String], Array[String]) {
  let errors = []
  let fields = match mode {
    User =>
      if names {
        match accounts.user_name(user.uid) {
          Some(name) => [name]
          None => {
            errors.push("cannot find name for user ID " + user.uid)
            [user.uid]
          }
        }
      } else {
        [user.uid]
      }
    Group | Groups => {
      let ids = if mode is Group {
        [user.gid]
      } else {
        accounts.group_ids(user)
      }
      if names {
        for i, gid in ids {
          match accounts.group_name(gid) {
            Some(name) => ids[i] = name
            None => errors.push("cannot find name for group ID " + gid)
          }
        }
      }
      ids
    }
    Full => {
      let uid = label(user.uid, accounts.user_name(user.uid))
      let gid = label(user.gid, accounts.group_name(user.gid))
      let groups = accounts.group_ids(user, include_login_gid=false)
      for i, group_id in groups {
        groups[i] = label(group_id, accounts.group_name(group_id))
      }
      ["uid=" + uid + " gid=" + gid + " groups=" + groups.join(",")]
    }
  }
  (fields, errors)
}
