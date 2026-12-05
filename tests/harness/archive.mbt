///|
#derive(FromJson, ToJson, Debug, Eq)
pub(all) struct ArchiveMember {
  path : String
  content_hex : String
}

///|
/// Read the member order and payloads with an independent system archiver.
/// The test profile uses portable member names and never extracts to disk.
async fn read_archive_members(
  root : String,
  path : String,
) -> Array[ArchiveMember] {
  let zip = path.has_suffix(".zip")
  guard zip || path.has_suffix(".tar") else {
    fail("unknown archive format: " + path)
  }
  let infozip = zip && @async.platform is Linux
  let tool = if infozip { "unzip" } else { "tar" }
  let archive = "./" + path
  let list = run(
    tool,
    if infozip {
      ["-Z1", archive]
    } else {
      ["-tf", archive]
    },
    cwd=root,
  )
  guard list.status == 0 else {
    fail("cannot list " + path + ": " + @utf8.decode_lossy(list.stderr))
  }
  let output = @utf8.decode(list.stdout).replace_all(old="\r\n", new="\n")
  let members : Array[ArchiveMember] = []
  let names : Set[String] = Set([])
  for row in output.split("\n") {
    if row.is_empty() {
      continue
    }
    let name = row.to_owned()
    guard !names.contains(name) else {
      fail("duplicate archive member: " + name)
    }
    names.insert(name)
    let plain = row.strip_suffix("/").unwrap_or(row).to_owned()
    let lookup = if zip {
      plain
    } else {
      plain.split("/").filter(part => part != "" && part != ".").join("/")
    }
    guard !plain.has_prefix("/") &&
      (
        safe_relative_path(lookup) ||
        (!zip && row.has_suffix("/") && lookup.is_empty())
      ) &&
      (!zip || !plain.has_prefix("-")) &&
      !plain.iter().any(c => c is ('*' | '?' | '[' | '\\')) else {
      fail(
        "archive observation requires a literal portable member name: " + name,
      )
    }
    let bytes = if row.has_suffix("/") {
      b""
    } else {
      let extracted = run(
        tool,
        if infozip {
          ["-p", archive, name]
        } else {
          ["-xOf", archive, "--", name]
        },
        cwd=root,
      )
      guard extracted.status == 0 else {
        fail("cannot inspect archive member: " + name)
      }
      extracted.stdout
    }
    members.push({ path: name, content_hex: @hex.encode(bytes[:]), })
  }
  members
}
