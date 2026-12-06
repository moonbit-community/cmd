///|
/// Portable fixture description. Text and hex are mutually exclusive.
#derive(FromJson, ToJson, Debug)
pub(all) struct FixtureFile {
  path : String
  content_hex : String?
  content_text : String?
  kind : String?
  target : String?
  mode : Int32?
  atime : String?
  mtime : String?
  readable : Bool?
}

///|
#derive(FromJson, ToJson, Debug)
pub(all) struct Normalization {
  field : String
  rule : String
  comment : String
}

///|
#derive(FromJson, ToJson, Debug)
pub(all) struct ExpectedFile {
  path : String
  exists : Bool?
  size_bytes : Int64?
  kind : String?
  content_text : String?
  content_hex : String?
  mode : Int32?
  target : String?
  same_identity_as : String?
  unchanged : Bool?
  mtime : String?
  atime : String?
  same_mtime_as : String?
  different_identity_as : String?
  same_mode_as : String?
  mode_mask : Int32?
  archive_members : Array[ArchiveMember]?
  tar_records : Array[TarRecord]?
}

///|
/// Schema 1 fields remain readable; optional additions describe schema 2 cases.
#derive(FromJson, ToJson, Debug)
pub(all) struct Case {
  id : String
  aliases : Array[String]?
  command : String
  related_commands : Array[String]?
  args : Array[String]
  stdin_hex : String?
  stdin_text : String?
  files : Array[FixtureFile]
  delay_ms : Int32?
  environment : Map[String, String]
  expected_status : Int32
  expected_rejection : String?
  normalizations : Array[Normalization]
  timeout_ms : Int32?
  comparison : String?
  oracle : Bool?
  inputs : Array[String]?
  isolated : Bool?
  expected_stdout_sha256 : String?
  expected_stdout_hex : String?
  expected_stdout_text : String?
  expected_stderr_hex : String?
  expected_stderr_text : String?
  expected_stdout_contains : String?
  expected_stderr_contains : String?
  diagnostic_reason : String?
  expected_stdout_ends_with_newline : Bool?
  expected_stderr_ends_with_newline : Bool?
  forbidden_stderr : Array[String]?
  coverage : Array[String]?
  host_platforms : Array[String]?
  observe : Array[String]?
  source_version : String?
  cwd : String?
  expected_files : Array[ExpectedFile]?
  expected_stdout_contains_all : Array[String]?
  expected_stderr_contains_all : Array[String]?
  stdout_order : String?
  expected_stdout_json : Json?
  stdout_json_lines : Bool?
}

///|
pub fn decode_hex(value : String, label : String) -> Bytes raise Failure {
  @hex.decode(value) catch {
    @hex.Malformed(_) => {
      guard value.length() % 2 == 0 else { fail("\{label}: odd hex length") }
      let digits = value.iter().take_while(c => c.is_ascii_hexdigit()).count()
      fail("\{label}: invalid hex at offset \{digits / 2 * 2}")
    }
  }
}

///|
pub fn input_bytes(
  hex : String?,
  text : String?,
  label : String,
) -> Bytes raise Failure {
  match (hex, text) {
    (Some(_), Some(_)) => fail("\{label}: specify text or hex, not both")
    (Some(value), None) => decode_hex(value, label)
    (None, Some(value)) => @utf8.encode(value)
    (None, None) => b""
  }
}

///|
pub fn Case::input(
  self : Case,
  root? : String,
  http_base? : String,
) -> Bytes raise Failure {
  input_bytes(
    self.stdin_hex,
    self.stdin_text.map(value => {
      match root {
        Some(root) => expand_text(value, root, http_base?)
        None => value
      }
    }),
    self.id + " stdin",
  )
}

///|
pub fn Case::working_directory(
  self : Case,
  root : String,
) -> String raise Failure {
  match self.cwd {
    None => root
    Some(relative) => {
      guard safe_relative_path(relative) else { fail("unsafe case cwd") }
      @path.Path(root).join(Path(relative)).to_string()
    }
  }
}

///|
pub fn case_directory_name(id : String) -> String {
  let digits = "0123456789abcdef"
  let name = StringBuilder()
  for character in id {
    if character is ('A'..<='Z' | '_') {
      let code = character.to_int()
      name.write_char('_')
      name.write_char(digits[code >> 4].unsafe_to_char())
      name.write_char(digits[code & 15].unsafe_to_char())
    } else {
      name.write_char(character)
    }
  }
  name.to_string()
}

///|
pub fn safe_relative_path(value : String) -> Bool {
  if value == "" || @path.Path(value).is_absolute() {
    return false
  }
  let normalized = value.replace_all(old="\\", new="/")
  if normalized.length() >= 2 && normalized[1] == ':' {
    return false
  }
  !normalized.split("/").any(part => part == "" || part == "." || part == "..")
}

///|
pub fn safe_symlink_target(value : String) -> Bool {
  if value == "" || @path.Path(value).is_absolute() {
    return false
  }
  let normalized = value.replace_all(old="\\", new="/")
  if normalized.length() >= 2 && normalized[1] == ':' {
    return false
  }
  !normalized.split("/").any(part => part == "..")
}

///|
pub fn controlled_environment(
  extra : Map[String, String],
) -> Map[String, String] {
  let result : Map[String, String] = { "LC_ALL": "C", "LANG": "C", "TZ": "UTC" }
  for name, value in extra {
    result[name] = value
  }
  result
}

///|
pub extend FixtureFile with @json.FromJson::{from_json}

///|
pub extend FixtureFile with ToJson::{to_json}

///|
pub extend FixtureFile with @debug.Debug::{to_repr}

///|
pub extend Normalization with @json.FromJson::{from_json}

///|
pub extend Normalization with ToJson::{to_json}

///|
pub extend Normalization with @debug.Debug::{to_repr}

///|
pub extend ExpectedFile with @json.FromJson::{from_json}

///|
pub extend ExpectedFile with ToJson::{to_json}

///|
pub extend ExpectedFile with @debug.Debug::{to_repr}

///|
pub extend Case with @json.FromJson::{from_json}

///|
pub extend Case with ToJson::{to_json}

///|
pub extend Case with @debug.Debug::{to_repr}
