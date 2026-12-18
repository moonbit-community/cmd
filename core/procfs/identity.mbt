///|
/// Numeric credentials reported by the running Linux process.
pub(all) struct Credentials {
  real_uid : String
  effective_uid : String
  real_gid : String
  effective_gid : String
  groups : Array[String]
}

///|
fn process_id(value : StringView) -> String raise {
  guard decimal_id(value) is Some(id) else {
    raise Failure::Failure("invalid Linux process credential")
  }
  id
}

///|
fn id_pair(fields : StringView) -> (String, String) raise {
  guard words(fields).to_array() is [real, effective, saved, filesystem] &&
    decimal_id(saved) is Some(_) &&
    decimal_id(filesystem) is Some(_) else {
    raise Failure::Failure("incomplete Linux process credentials")
  }
  (process_id(real), process_id(effective))
}

///|
fn parse_credentials(status : String) -> Credentials raise {
  let mut uid = None
  let mut gid = None
  let mut extra = None
  for line in status.split("\n") {
    guard line.split_once(":") is Some((key, fields)) else { continue }
    match key {
      "Uid" => uid = Some(id_pair(fields))
      "Gid" => gid = Some(id_pair(fields))
      "Groups" => extra = Some(fields)
      _ => continue
    }
    if uid is Some(_) && gid is Some(_) && extra is Some(_) {
      break
    }
  }
  guard uid is Some((real_uid, effective_uid)) else {
    raise Failure::Failure("missing process credential Uid:")
  }
  guard gid is Some((real_gid, effective_gid)) else {
    raise Failure::Failure("missing process credential Gid:")
  }
  guard extra is Some(fields) else {
    raise Failure::Failure("missing process credential Groups:")
  }
  let groups = [real_gid]
  if effective_gid != real_gid {
    groups.push(effective_gid)
  }
  for value in words(fields) {
    let id = process_id(value)
    if id != real_gid && id != effective_gid {
      groups.push(id)
    }
  }
  { real_uid, effective_uid, real_gid, effective_gid, groups, }
}

///|
pub async fn credentials() -> Credentials {
  guard @async.platform is Linux else {
    raise Failure::Failure("process credentials require Linux procfs")
  }
  parse_credentials(@fs.read_text("/proc/self/status"))
}
