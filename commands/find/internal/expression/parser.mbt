///|
pub(all) suberror ParseError {
  ParseError(String)
}

///|
// GNU reports an unknown type using the first offending byte, even in UTF-8.
pub(all) suberror UnknownType {
  UnknownType(String, Byte)
}

///|
pub(all) enum Comparison {
  Exact
  Less
  Greater
}

///|
pub(all) enum Output {
  Stdout
  Stderr
  File(Int32)
}

///|
pub(all) enum PrintStyle {
  Path(zero~ : Bool)
  Formatted(Array[FormatPart])
}

///|
pub(all) enum ExecMode {
  Each
  Confirm
  Batch(Int32)
}

///|
pub(all) enum Action {
  Write(Output, PrintStyle)
  Exec(Array[String], ExecMode, in_dir~ : Bool)
  Delete
  Quit
}

///|
pub(all) enum LinkPattern {
  Never
  AnyTarget
  NeedsText
}

///|
pub(all) enum Expression {
  Observed(Expression, Predicate)
  Always(Bool)
  Name(@fswalk.Glob, rate~ : Float)
  Path(@fswalk.Glob, rate~ : Float)
  Regex(@bytere.WholeRegex, rate~ : Float)
  Kind(Set[Byte])
  LinkName(LinkPattern, rate~ : Float)
  Empty
  Inode(Comparison, UInt64)
  Filesystem(String, rate~ : Float)
  Size(Comparison, UInt64, UInt64)
  TimeAge(@fsops.TimestampKind, TimeTest, rate~ : Float)
  Newer(@fsops.TimestampKind, @fsops.FileTimestamp, rate~ : Float)
  Used(TimeTest)
  Readable
  Writable
  Executable
  SameFile(@xfs.FileIdentity)
  XKind(Set[Byte])
  Action(Action)
  Prune
  Not(Expression)
  And(Expression, Expression)
  Or(Expression, Expression)
  Comma(Expression, Expression)
}

///|
pub(all) enum LinkMode {
  Physical
  Arguments
  Logical
}

///|
pub fn LinkMode::follows(self : LinkMode, depth : Int32) -> Bool {
  self is Logical || (self is Arguments && depth == 0)
}

///|
pub(all) enum WarningMode {
  Quiet
  Warn
  Posix
}

///|
pub(all) struct Parser {
  mut dialect : @bytere.RegexDialect
  mut warnings : WarningMode
  warn : async (Bytes) -> Unit
  mut ignore_race : Bool
  optimization : Optimization
  mut links : LinkMode
  tokens : Array[String]
  roots : Array[String]
  open_output : async (String) -> Output
  read_identity : async (String, Bool) -> @xfs.FileIdentity
  filesystems : @mountinfo.Table
  read_reference : async (@fsops.TimestampKind, String, Bool) -> @fsops.FileTimestamp
  mut files_from : String?
  path_exists : async (String) -> Bool
  now : @fsops.FileTimestamp
  mut daystart : @fsops.FileTimestamp?
  mut pos : Int32
  mut min_depth : Int32
  mut max_depth : Int32
  mut depth_first : Bool
  mut same_device : Bool
  mut explicit_depth : Bool
  actions : Array[Action]
}

///|
pub fn Parser::implicit_print(self : Parser) -> Bool {
  self.actions.all(action => action is Quit)
}

///|
pub fn looks_like_expression(token : String, leading~ : Bool) -> Bool {
  match token {
    "!" | "(" => true
    ")" | "," => !leading
    _ => token.length() > 1 && token.has_prefix("-")
  }
}

///|
fn Parser::peek(self : Parser) -> String? {
  self.tokens.get(self.pos)
}

///|
fn Parser::take(self : Parser) -> String raise ParseError {
  guard self.tokens.get(self.pos) is Some(token) else {
    raise ParseError("missing expression argument")
  }
  self.pos += 1
  token
}

///|
fn parse_depth(text : String, option : String) -> Int32 raise ParseError {
  guard !text.is_empty() && text.iter().all(c => c is ('0'..<='9')) else {
    raise ParseError(
      "Expected a positive decimal integer argument to \{option}, but got \{@quoting.locale_word(text)}",
    )
  }
  let number = text.trim_start(chars="0")
  if number.is_empty() {
    return 0
  }
  let value = @string.parse_int64(number, radix=10) catch {
    _ => raise ParseError(text + ": Numerical result out of range")
  }
  if value == 0x7fffffffffffffffL {
    raise ParseError(text)
  }
  guard value <= 0x7fffffffL else {
    raise ParseError(text + ": Numerical result out of range")
  }
  value.to_int()
}

///|
fn parse_file_types(text : String, option : String) -> Set[Byte] raise {
  let bytes = @utf8.encode(text)
  guard !bytes.is_empty() else {
    raise ParseError(
      "Arguments to \{option} should contain at least one letter",
    )
  }
  let types : Set[Byte] = Set([])
  for i = 0; i < bytes.length(); i = i + 2 {
    let kind = bytes[i]
    match kind {
      b'b' | b'c' | b'd' | b'f' | b'l' | b'p' | b's' => ()
      b'D' =>
        raise ParseError(
          "\{option} D is not supported because Solaris doors are not supported on the platform find was compiled on.",
        )
      _ => raise UnknownType(option, kind)
    }
    if types.contains(kind) {
      raise ParseError(
        "Duplicate file type '\{kind.to_int().to_char().unwrap()}' in the argument list to \{option}.",
      )
    }
    types.insert(kind)
    if i + 1 < bytes.length() {
      if bytes[i + 1] != b',' {
        raise ParseError(
          "Must separate multiple arguments to \{option} using: ','",
        )
      }
      if i + 2 == bytes.length() {
        raise ParseError(
          "Last file type in list argument to \{option} is missing, i.e., list is ending on: ','",
        )
      }
    }
  }
  types
}

///|
fn parse_comparison(text : String) -> (Comparison, String) {
  if text.has_prefix("+") {
    (Greater, text[1:].to_owned())
  } else if text.has_prefix("-") {
    (Less, text[1:].to_owned())
  } else {
    (Exact, text)
  }
}

///|
fn require_procfs(option : String) -> Unit raise ParseError {
  guard @async.platform is Linux else {
    raise ParseError("\{option} requires Linux procfs")
  }
}

///|
// GNU strips one comparison sign before parsing a decimal uintmax_t. The
// remaining number accepts leading C whitespace and one optional plus.
fn unsigned_decimal(raw : StringView) -> UInt64? {
  let digits = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let digits = digits.strip_prefix("+").unwrap_or(digits)
  guard !digits.is_empty() else { return None }
  let mut value = 0UL
  for ch in digits {
    guard ch is ('0'..<='9') else { return None }
    let digit = (ch.to_int() - 0x30).to_uint64()
    if value > (0xffffffffffffffffUL - digit) / 10UL {
      return None
    }
    value = value * 10UL + digit
  }
  Some(value)
}

///|
// GNU diagnoses malformed modes before it needs any entry metadata.
fn validate_mode(text : String) -> Unit raise ParseError {
  let mode = if text.has_prefix("-") || text.has_prefix("/") {
    text[1:]
  } else {
    text[:]
  }
  let valid = lexmatch mode with longest {
    re"^[+=\-]?0*[0-7]{1,4}$" => !text.has_prefix("+")
    re"^[ugoa]*([+=\-]([rwxXst]*|[ugo]))+(,[ugoa]*([+=\-]([rwxXst]*|[ugo]))+)*$" =>
      true
    _ => false
  }
  if !valid {
    raise ParseError("invalid mode " + @quoting.locale_word(text))
  }
}

///|
fn parse_size(text : String) -> (Comparison, UInt64, UInt64) raise ParseError {
  if text == "" {
    raise ParseError("invalid null argument to -size")
  }
  let (comparison, raw) = parse_comparison(text)
  let end = raw.length() - 1
  let (end, unit) = match raw.rev_iter().next() {
    Some('b') => (end, 512UL)
    Some('c') => (end, 1UL)
    Some('w') => (end, 2UL)
    Some('k' | 'K') => (end, 1024UL)
    Some('M') => (end, 1048576UL)
    Some('G') => (end, 1073741824UL)
    Some('0'..<='9') => (raw.length(), 512UL)
    Some(suffix) => raise ParseError("invalid -size type `\{suffix}'")
    None => raise ParseError("Invalid argument `\{text}' to -size")
  }
  guard unsigned_decimal(raw[:end]) is Some(value) else {
    raise ParseError("Invalid argument `\{text}' to -size")
  }
  (comparison, value, unit)
}

///|
pub fn size_units(bytes : Int64, unit : UInt64) -> UInt64 {
  let bytes = bytes.reinterpret_as_uint64()
  bytes / unit + (if bytes % unit == 0UL { 0UL } else { 1UL })
}

///|
fn timestamp_kind(code : Byte) -> @fsops.TimestampKind? {
  match code {
    b'a' => Some(AccessTime)
    b'c' => Some(StatusChangeTime)
    b'm' => Some(ModificationTime)
    _ => None
  }
}

///|
fn Parser::action(self : Parser, action : Action) -> Expression {
  self.actions.push(action)
  Action(action)
}

///|
fn Parser::operand(self : Parser, option : String) -> String raise ParseError {
  guard self.peek() is Some(_) else {
    raise ParseError("missing argument to `\{option}'")
  }
  self.take()
}

///|
async fn Parser::newer(
  self : Parser,
  field : @fsops.TimestampKind,
  reference : @fsops.TimestampKind,
  option : String,
) -> Expression {
  let path = self.operand(option)
  let stamp = (self.read_reference)(reference, path, self.links.follows(0))
  Newer(field, stamp, rate=self.timestamp_rate(stamp))
}

///|
async fn Parser::read_predicate(self : Parser, token : String) -> Expression {
  if token.has_prefix("-newer") && token != "-newer" {
    let name = @utf8.encode(token)
    if name.length() != 8 {
      raise ParseError("unknown predicate `\{token}'")
    }
    let invalid = "invalid predicate `\{token}'"
    if name[6] == b'B' || name[7] == b'B' {
      raise ParseError(
        "This system does not provide a way to find the birth time of a file.\nfind: " +
        invalid,
      )
    }
    guard timestamp_kind(name[6]) is Some(field) else {
      raise ParseError(invalid)
    }
    let reference = timestamp_kind(name[7])
    guard reference is Some(_) || name[7] == b't' else {
      raise ParseError(invalid)
    }
    guard self.peek() is Some(_) else {
      raise ParseError(
        "The " + @quoting.locale_word(token) + " test needs an argument",
      )
    }
    if reference is Some(kind) {
      return self.newer(field, kind, token)
    }
    let stamp = self.reference_time(self.operand(token))
    return Newer(field, stamp, rate=self.timestamp_rate(stamp))
  }
  match token {
    "-regextype" => {
      self.dialect = parse_regex_type(self.operand(token))
      Always(true)
    }
    "-regex" | "-iregex" => {
      let pattern = self.operand(token)
      Regex(
        parse_regex(pattern, self.dialect, insensitive=token == "-iregex"),
        rate=pattern_rate(pattern, regex=true),
      )
    }
    "-name" | "-iname" => {
      let pattern = self.operand(token)
      if self.warnings is Warn && pattern != "/" && pattern.contains("/") {
        let option = if token == "-name" { "-wholename" } else { "-iwholename" }
        (self.warn)(
          @utf8.encode(
            "'\{token}' matches against basenames only, but the given pattern contains a directory separator ('/'), thus the expression will evaluate to false all the time.  Did you mean '\{option}'?",
          ),
        )
      }
      Name(
        @fswalk.Glob::compile(pattern, insensitive=token == "-iname"),
        rate=pattern_rate(pattern),
      )
    }
    "-path" | "-wholename" | "-ipath" | "-iwholename" => {
      let pattern = self.operand(token)
      let glob = @fswalk.Glob::compile(
        pattern,
        insensitive=token == "-ipath" || token == "-iwholename",
      )
      let infeasible = !(self.warnings is Posix) &&
        pattern.has_suffix("/") &&
        !self.roots.any(root => glob.matches(root))
      if infeasible {
        (self.warn)(
          @utf8.encode(
            "\{token} \{pattern} will not match anything because it ends with /.",
          ),
        )
      }
      Path(glob, rate=if infeasible { 1.0e-8 } else { pattern_rate(pattern) })
    }
    "-warn" | "-nowarn" => {
      if !(self.warnings is Posix) {
        self.warnings = if token == "-warn" { Warn } else { Quiet }
      }
      Always(true)
    }
    "-type" | "-xtype" => {
      let types = parse_file_types(self.operand(token), token)
      if token == "-type" {
        Kind(types)
      } else {
        XKind(types)
      }
    }
    "-lname" | "-ilname" => {
      let pattern = self.operand(token)
      // A symlink always stores a nonempty target. Only a match that
      // depends on its contents needs the host's readlink operation.
      let target : LinkPattern = if pattern.is_empty() {
        Never
      } else if pattern.iter().all(c => c == '*') {
        AnyTarget
      } else {
        NeedsText
      }
      LinkName(target, rate=pattern_rate(pattern) * 0.1)
    }
    "-context" => {
      ignore(self.operand(token))
      raise ParseError("invalid predicate -context: SELinux is not enabled.")
    }
    "-empty" => Empty
    "-ls" | "-fls" | "-nouser" | "-nogroup" | "-user" | "-group" | "-perm" => {
      match token {
        "-fls" => ignore(self.operand(token))
        "-user" | "-group" => {
          let word = self.operand(token)
          if word.is_empty() ||
            (
              word.iter().all(c => c is ('0'..<='9')) &&
              !(unsigned_decimal(word) is Some(0UL..<=0xffffffffUL))
            ) {
            let kind = if token == "-user" {
              "user name or UID"
            } else {
              "group name or GID"
            }
            raise ParseError(
              "invalid \{kind} argument to \{token}: " +
              @quoting.locale_word(word),
            )
          }
        }
        "-perm" => validate_mode(self.operand(token))
        _ => ()
      }
      raise ParseError("unsupported file metadata for \{token}")
    }
    "-inum" | "-uid" | "-gid" | "-links" => {
      let text = self.operand(token)
      let (comparison, raw) = parse_comparison(text)
      guard unsigned_decimal(raw) is Some(value) else {
        raise ParseError(
          "non-numeric argument to \{token}: " + @quoting.locale_word(text),
        )
      }
      guard token == "-inum" else {
        raise ParseError("unsupported file metadata for \{token}")
      }
      require_procfs(token)
      Inode(comparison, value)
    }
    "-fstype" => {
      let name = self.operand(token)
      require_procfs(token)
      let rate : Float? = match self.filesystems.classify(name) {
        Root => Some(0.7)
        Mounted => Some(0.3)
        Absent => None
      }
      if self.optimization >= TypeFirst && rate is None {
        Always(false)
      } else {
        Filesystem(name, rate=rate.unwrap_or(0.3))
      }
    }
    "-xdev" | "-mount" => {
      require_procfs(token)
      self.same_device = true
      Always(true)
    }
    "-size" => {
      let (comparison, value, unit) = parse_size(self.operand(token))
      Size(comparison, value, unit)
    }
    "-mtime" | "-mmin" | "-atime" | "-amin" | "-ctime" | "-cmin" => {
      let field = timestamp_kind(token[1].to_byte()).unwrap()
      let unit = if token.has_suffix("min") { 60L } else { 86400L }
      let query = parse_time_test(
        self.operand(token),
        self.daystart.unwrap_or(self.now),
        unit,
      )
      TimeAge(field, query, rate=self.timestamp_rate(query.reference))
    }
    "-samefile" =>
      SameFile((self.read_identity)(self.operand(token), self.links.follows(0)))
    "-newer" => self.newer(ModificationTime, ModificationTime, token)
    "-anewer" => self.newer(AccessTime, ModificationTime, token)
    "-cnewer" => self.newer(StatusChangeTime, ModificationTime, token)
    "-used" =>
      Used(parse_time_test(self.operand(token), self.now, 86400L, used=true))
    "-readable" => Readable
    "-writable" => Writable
    "-executable" => Executable
    "-depth" | "-d" => {
      if token == "-d" && self.warnings is Warn {
        (self.warn)(
          @utf8.encode(
            "the -d option is deprecated; please use -depth instead, because the latter is a POSIX-compliant feature.",
          ),
        )
      }
      self.depth_first = true
      self.explicit_depth = true
      Always(true)
    }
    // Traversal always reads directory entries, independently of link counts.
    "-noleaf" => Always(true)
    "-ignore_readdir_race" | "-noignore_readdir_race" => {
      self.ignore_race = token == "-ignore_readdir_race"
      Always(true)
    }
    "-follow" => {
      self.links = Logical
      Always(true)
    }
    "-prune" => Prune
    "-maxdepth" => {
      self.max_depth = parse_depth(self.operand(token), token)
      Always(true)
    }
    "-mindepth" => {
      self.min_depth = parse_depth(self.operand(token), token)
      Always(true)
    }
    "-print" | "-print0" =>
      self.action(Write(Stdout, Path(zero=token == "-print0")))
    "-fprint" | "-fprint0" => {
      let output = (self.open_output)(self.operand(token))
      self.action(Write(output, Path(zero=token == "-fprint0")))
    }
    "-printf" =>
      self.action(
        Write(Stdout, Formatted(self.parse_format(self.operand(token)))),
      )
    "-fprintf" => {
      let path = self.operand(token)
      guard self.peek() is Some(_) else {
        raise ParseError("invalid argument `\{path}' to `-fprintf'")
      }
      let format = self.take()
      let output = (self.open_output)(path)
      self.action(Write(output, Formatted(self.parse_format(format))))
    }
    "-quit" => self.action(Quit)
    "-exec" | "-ok" | "-execdir" | "-okdir" => self.parse_exec(token)
    "-delete" => {
      self.depth_first = true
      self.action(Delete)
    }
    "-true" => Always(true)
    "-false" => Always(false)
    _ if token.has_prefix("--") =>
      raise ParseError(
        @args.with_help_hint("find", "unknown predicate `\{token}'"),
      )
    _ => raise ParseError("unknown predicate `\{token}'")
  }
}

///|
// GNU resolves predicate operands, including output files and references, in
// argv order before checking parentheses or operator precedence.
pub async fn Parser::parse(
  self : Parser,
  trace~ : Diagnostics? = None,
) -> Expression {
  let terms : Array[Term] = []
  let mut previous = "("
  let mut first_argument : String? = None
  while self.peek() is Some(token) {
    self.pos += 1
    if !looks_like_expression(token, leading=false) {
      let hint = if (self.path_exists)(token) {
        "\nfind: possible unquoted pattern after predicate `\{previous}'?"
      } else {
        ""
      }
      raise ParseError("paths must precede expression: `\{token}'" + hint)
    }
    previous = token
    match token {
      "-warn" | "-nowarn" | "-follow" | "-daystart" | "-regextype" => ()
      "-noleaf"
      | "-mount"
      | "-xdev"
      | "-mindepth"
      | "-maxdepth"
      | "-d"
      | "-depth"
      | "-ignore_readdir_race"
      | "-noignore_readdir_race"
      | "-files0-from" =>
        if self.warnings is Warn && first_argument is Some(first) {
          (self.warn)(
            @utf8.encode(
              "you have specified the global option \{token} after the argument \{first}, but global options are not positional, i.e., \{token} affects tests specified before it as well as those specified after it.  Please specify global options before other arguments.",
            ),
          )
        }
      _ => if first_argument is None { first_argument = Some(token) }
    }
    let kind : TermKind = match token {
      "-files0-from" | "-daystart" => {
        if token == "-files0-from" {
          self.files_from = Some(self.operand(token))
        } else if self.daystart is None {
          let start = @time_zone.load(fallback_utc=true).at_unix(
            self.now.seconds,
          ) catch {
            // GNU falls back to UTC when local time cannot be determined.
            _ => @time.unix(self.now.seconds)
          }
          self.daystart = Some(daystart_origin(start))
        }
        // These options add no expression term. GNU uses the last spelling
        // when diagnosing the preceding operator.
        if terms.last() is Some(last) {
          last.spelling = token
        }
        continue
      }
      "(" => Open
      ")" => Close
      "!" | "-not" => Negate
      "-a" | "-and" => Conjunction
      "-o" | "-or" => Disjunction
      "," => ListOperator
      _ => {
        let start = self.pos
        let predicate = self.read_predicate(token)
        if trace is Some(_) {
          let arg = if self.pos > start {
            Some(self.tokens[start])
          } else {
            None
          }
          Primary(predicate.observe_primary(token, arg))
        } else {
          Primary(predicate)
        }
      }
    }
    terms.push({ kind, spelling: token, })
  }
  if trace is Some(diagnostics) {
    diagnostics.list(terms, self.implicit_print())
  }
  if terms.is_empty() {
    return Always(true)
  }
  let cursor : Terms = { terms, pos: 0, implicit_print: self.implicit_print(), }
  let expression = cursor.expression(1)
  if cursor.pos < terms.length() {
    raise ParseError("you have too many ')'")
  }
  expression
}
