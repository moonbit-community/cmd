///|
pub(all) suberror PatternError {
  PatternError(String)
}

///|
/// A reversible one-code-unit-per-byte view for C-locale text algorithms.
pub fn text(data : BytesView) -> String {
  let out = StringBuilder()
  for b in data {
    out.write_char(b.to_int().unsafe_to_char())
  }
  out.to_string()
}

///|
pub fn bytes(value : StringView) -> Bytes {
  Bytes::from_array(value.iter().map(c => c.to_int().to_byte()).collect())
}

///|
pub fn argument(value : String) -> String {
  text(@utf8.encode(value))
}

///|
struct Pattern {
  program : Array[Instruction]
  conditions : Array[Array[Assertion]]
  empty_next : Array[Int32]
  original_nodes : Int32
  entry : Int32
  groups : Int32
  backreferences : Bool
  ignore_case : Bool
  literal : LiteralPattern?
  prefix : String
  required_literal : Bytes
}

///|
priv struct LiteralPattern {
  text : String
  begin : Bool
  end : Bool
}

///|
pub(all) struct Hit {
  start : Int32
  end : Int32
  groups : Array[String?]
}

///|
pub fn compile(
  pattern : String,
  extended~ : Bool = false,
  emacs~ : Bool = false,
  grep_syntax~ : Bool = false,
  ignore_case~ : Bool = false,
) -> Pattern raise {
  compile_bytes(
    pattern,
    Grammar::record(extended, emacs, grep_syntax),
    ignore_case,
  )
}

///|
fn compile_bytes(
  pattern : String,
  grammar : Grammar,
  ignore_case : Bool,
) -> Pattern raise PatternError {
  let parser = Parser::{
    source: pattern,
    scalar_sets: None,
    grammar,
    ignore_case,
    index: 0,
    groups: 0,
    available: 0,
    backreferences: false,
    depth: 0,
  }
  let tree = parser.expression()
  guard parser.index == pattern.length() else {
    raise PatternError("unmatched closing parenthesis")
  }
  let program = [Instruction::Accept]
  let entry = tree.emit(program, 0)
  let original_nodes = program.length()
  let (conditions, empty_next) = if parser.backreferences {
    constrain_program(program)
  } else {
    (
      Array::makei(program.length(), _ => []),
      Array::makei(program.length(), _ => 0),
    )
  }
  let prefix = StringBuilder()
  ignore(tree.literal_prefix(prefix))
  {
    program,
    conditions,
    empty_next,
    original_nodes,
    entry,
    groups: parser.groups,
    backreferences: parser.backreferences,
    ignore_case,
    literal: tree.literal_pattern(),
    prefix: prefix.to_string(),
    required_literal: bytes(tree.required_literal()),
  }
}

///|
pub fn Pattern::group_count(self : Pattern) -> Int32 {
  self.groups
}

///|
/// Return the positions of the winning match without copying group strings.
///
/// ```mbt check
/// test {
///   let re = @bytere.compile("(a)(a)", extended=true)
///   let hit = re.find_spans("xaa").unwrap()
///   assert_eq(hit.group(2), Some((2, 3)))
/// }
/// ```
pub fn Pattern::find_spans(
  self : Pattern,
  value : StringView,
  start~ : Int32 = 0,
) -> Spans? {
  self.search(value, start, false, false, true)
}

///|
/// Choose the earliest start, then the longest match. Captured strings are
/// allocated only after the winning byte spans have been selected.
pub fn Pattern::find(
  self : Pattern,
  value : String,
  start~ : Int32 = 0,
) -> Hit? {
  self
  .find_spans(value, start~)
  .map(result => {
    let groups = Array::makei(self.groups + 1, i => {
      result.group(i).map(range => value[range.0:range.1].to_owned())
    })
    { start: result.start, end: result.end, groups, }
  })
}

///|
/// Search without allocating captured strings. Whole-record and word filters
/// apply to each accepting state, including shorter alternatives at one start.
pub fn Pattern::find_span(
  self : Pattern,
  value : String,
  start~ : Int32 = 0,
  whole~ : Bool = false,
  word~ : Bool = false,
) -> (Int32, Int32)? {
  self.search(value, start, whole, word, false).map(hit => (hit.start, hit.end))
}

///|
/// Test acceptance without restoring output capture registers, as GNU csplit
/// and sed regex addresses do. Ambiguous backreferences can be accepted even
/// when GNU's separate output-register selection would fail.
pub fn Pattern::is_match(self : Pattern, value : String) -> Bool {
  self.search(value, 0, false, false, false, restore_registers=false) is Some(_)
}

///|
/// Search starts from end-1 towards zero, selecting the longest match at the
/// rightmost start within the borrowed logical prefix. Empty matches at end
/// are excluded so callers can advance by a previous match's start.
pub fn Pattern::rfind_span(
  self : Pattern,
  value : String,
  end : Int32,
) -> (Int32, Int32)? {
  if end <= 0 || end > value.length() {
    return None
  }
  let value = value[:end]
  for start = end - 1; start >= 0; start = start - 1 {
    if !self.prefix_at(value, start) {
      continue
    }
    if self.backreferences {
      match self.reference_result(ByteText(value), start, false, false, true) {
        Matched(hit) => return Some((hit.start, hit.end))
        InvalidSelection => return None
        Miss => ()
      }
    } else if self.ordinary(value, start, false, false, false, start_only=true)
      is Some(hit) {
      return Some((hit.start, hit.end))
    }
  }
  None
}

///|
/// Return the GNU C-locale regex diagnostic without a command prefix.
///
/// ```mbt check
/// test {
///   try @bytere.compile_posix("\\1") catch {
///     err => assert_eq(err.gnu_message(), "Invalid back reference")
///   } noraise {
///     _ => fail("expected an invalid backreference")
///   }
/// }
/// ```
pub fn PatternError::gnu_message(self : PatternError) -> String {
  let PatternError(reason) = self
  match reason {
    "unmatched opening parenthesis" => "Unmatched ( or \\("
    "unmatched closing parenthesis" => "Unmatched ) or \\)"
    "trailing backslash in regular expression" => "Trailing backslash"
    "invalid backreference" => "Invalid back reference"
    "invalid bracket range" => "Invalid range end"
    "invalid character class name" => "Invalid character class name"
    "invalid C-locale collating element" | "Invalid collation character" =>
      "Invalid collation character"
    "unterminated bracket expression" | "unterminated bracket element" =>
      "Unmatched [, [^, [:, [., or [="
    "repetition operator has no preceding expression" =>
      "Invalid preceding regular expression"
    "invalid repetition interval"
    | "reversed repetition interval"
    | "empty repetition interval" => "Invalid content of \\{\\}"
    "unmatched interval opening" => "Unmatched \\{"
    "repetition interval exceeds 32767" => "Regular expression too big"
    _ => "Invalid regular expression"
  }
}
