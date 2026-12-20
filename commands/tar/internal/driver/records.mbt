///|
priv suberror TarUsage {
  TarUsage(String)
  TarSyntax(String)
  StatusOne
  TarBytes(Bytes)
}

///|
fn number(value : StringView) -> UInt64? {
  let text = value.trim_start(chars=" \t\r\n\u000b\u000c")
  let digits = text.strip_prefix("+").unwrap_or(text)
  guard !digits.is_empty() && digits.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  Some(@string.parse_uint64(digits, radix=10)) catch {
    _ => None
  }
}

///|
fn record_bytes(value : String) -> UInt64? {
  if number(value[:]) is Some(size) {
    return Some(size)
  }
  guard !value.is_empty() else { return None }
  let multiplier : UInt64 = match value.get_char(value.length() - 1) {
    Some('c') => 1UL
    Some('w') => 2UL
    Some('b') => 512UL
    Some('B' | 'k' | 'K') => 1024UL
    Some('m' | 'M') => 1UL << 20
    Some('g' | 'G') => 1UL << 30
    Some('t' | 'T') => 1UL << 40
    Some('P') => 1UL << 50
    _ => return None
  }
  let stem = value[:value.length() - 1]
  let units = if stem.is_empty() { Some(1UL) } else { number(stem) }
  guard units is Some(n) && n <= 0xffffffffffffffffUL / multiplier else {
    return None
  }
  Some(n * multiplier)
}

///|
#derive(Eq)
priv enum Operation {
  Create
  List
  Extract
  TestLabel
  Append
  Update
  Delete
  Concatenate
  Compare
}

///|
priv struct ArchiveOptions {
  operation : Operation?
  headers : @ustar.HeaderOptions
  warnings : Warnings
  record_size : UInt64
  transforms : @ustar.Transforms
  strip : Int32
  occurrence : UInt64
  quoting : NameQuoting
  order : MemberOrder
}

///|
priv enum MemberOrder {
  Filesystem
  Name
  Inode
}

///|
fn MemberOrder::apply(
  self : MemberOrder,
  children : Array[String],
) -> Unit raise {
  guard children.length() > 1 else { return }
  match self {
    Filesystem => ()
    Name => {
      let keyed = children.map(name => (@utf8.encode(name), name))
      keyed.sort_by((a, b) => a.0.lexical_compare(b.0))
      for i, pair in keyed {
        children[i] = pair.1
      }
    }
    Inode =>
      raise @archivefs.ArchiveError(
        "unsupported capability: numeric directory-entry inode ordering",
      )
  }
}

///|
fn archive_options(parsed : @args.ParsedArgs) -> ArchiveOptions raise {
  let formats = parsed.values("format").iter()
  let warning_values = parsed.values("warning").iter()
  let mut warnings = { ..Warnings::all(true), existing_file: false, }
  let modes = parsed.values("mode").iter()
  let owners = parsed.values("owner").iter()
  let groups = parsed.values("group").iter()
  let numeric = parsed.contains("numeric-owner")
  let mut operation : Operation? = None
  fn choose(next : Operation) -> Unit raise {
    if operation is Some(previous) && previous != next {
      raise TarUsage(
        "You may not specify more than one '-Acdtrux', '--delete' or  '--test-label' option",
      )
    }
    operation = Some(next)
  }
  let mut old_files = None
  let mut format : @ustar.Format = if parsed.contains("pax-option") {
    Pax
  } else {
    Gnu
  }
  let pax_options = parsed.values("pax-option").iter()
  let mut pax : @ustar.PaxOptions = { ..@ustar.defaults.pax, delete: [], }
  let mut headers = @ustar.defaults
  let factors = parsed.values("blocking-factor").iter()
  let sizes = parsed.values("record-size").iter()
  let transforms = @ustar.Transforms::new()
  let expressions = parsed.values("transform").iter()
  let counts = parsed.values("strip-components").iter()
  let occurrences = parsed.occurrences.get("occurrence").unwrap_or([]).iter()
  let styles = parsed.values("quoting-style").iter()
  let orders = parsed.values("sort").iter()
  let mut order = Filesystem
  let add_chars = parsed.values("quote-chars").iter()
  let remove_chars = parsed.values("no-quote-chars").iter()
  let quoting = {
    style: @quoting.Style::Escape,
    extra: Set([]),
    profile: @textwidth.current(),
  }
  let mut record_size = 10240UL
  let mut strip = 0
  let mut occurrence = 0UL
  for option in parsed.order {
    match option {
      "verbose" => warnings = { ..warnings, existing_file: true, }
      "warning" => warnings = warnings.change(warning_values.next().unwrap())
      "create" => choose(Create)
      "list" => choose(List)
      "extract" => choose(Extract)
      "test-label" => choose(TestLabel)
      "append" => choose(Append)
      "update" => choose(Update)
      "delete" => choose(Delete)
      "concatenate" => choose(Concatenate)
      "compare" => choose(Compare)
      "keep-old-files" | "skip-old-files" => {
        if old_files is Some(previous) && previous != option {
          raise TarUsage("'--\{option}' cannot be used with '--\{previous}'")
        }
        old_files = Some(option)
      }
      "format" => {
        let value = formats.next().unwrap()
        format = match value {
          "gnu" => Gnu
          "oldgnu" => OldGnu
          "v7" => V7
          "ustar" => Ustar
          "pax" | "posix" => Pax
          _ => raise TarUsage(value + ": Invalid archive format")
        }
      }
      "posix" => format = Pax
      "pax-option" => pax = pax_options_for(pax, pax_options.next().unwrap())
      "old-archive" => format = V7
      "owner" =>
        headers = {
          ..headers,
          owner: owner_field(owners.next().unwrap(), quoting, numeric~),
        }
      "group" =>
        headers = {
          ..headers,
          group: owner_field(groups.next().unwrap(), quoting, numeric~),
        }
      "mode" => {
        let mode = modes.next().unwrap()
        fn apply(initial : Int32, directory : Bool) -> Int32 raise {
          @filemode.creation(mode, initial~, directory~).bits catch {
            _ =>
              raise @archivefs.ArchiveError(
                "Invalid mode given on option\ntar: Error is not recoverable: exiting now",
              )
          }
        }
        headers = {
          ..headers,
          file_mode: apply(@ustar.defaults.file_mode, false),
          directory_mode: apply(@ustar.defaults.directory_mode, true),
        }
      }
      "sort" => {
        let value = @args.gnu_choice("--sort", orders.next().unwrap(), [
          ["none"],
          ["name"],
          ["inode"],
        ]) catch {
          CliError(message~, ..) => raise @archivefs.ArchiveError(message)
        }
        order = match value {
          "name" => Name
          "inode" => Inode
          _ => Filesystem
        }
      }
      "help" | "version" | "usage" => break
      "quoting-style" => {
        let name = styles.next().unwrap()
        guard @quoting.Style::parse(name) is Some(style) else {
          raise @archivefs.ArchiveError(
            "Unknown quoting style '" +
            name +
            "'. Try 'tar --quoting-style=help' to get a list.\ntar: Error is not recoverable: exiting now",
          )
        }
        quoting.style = style
      }
      "quote-chars" =>
        for byte in @utf8.encode(add_chars.next().unwrap()) {
          quoting.extra.insert(byte)
        }
      "no-quote-chars" =>
        for byte in @utf8.encode(remove_chars.next().unwrap()) {
          quoting.extra.remove(byte)
        }
      "occurrence" =>
        match occurrences.next().unwrap() {
          None => occurrence = 1UL
          Some(arg) => {
            guard number(arg[:]) is Some(n) else {
              raise TarBytes(
                quoting.name(@utf8.encode(arg), colon=true) +
                b": Invalid number\ntar: Error is not recoverable: exiting now",
              )
            }
            occurrence = n
          }
        }
      "transform" => transforms.add(expressions.next().unwrap())
      "strip-components" => {
        let arg = counts.next().unwrap()
        guard number(arg[:]) is Some(n) else {
          raise TarUsage(arg + ": Invalid number of elements")
        }
        strip = n.min(2147483647UL).to_int()
      }
      "blocking-factor" => {
        let arg = factors.next().unwrap()
        guard number(arg[:]) is Some(n) && n > 0UL && n <= 2147483647UL else {
          raise TarUsage(arg + ": Invalid blocking factor")
        }
        record_size = n * 512UL
      }
      "record-size" => {
        let arg = sizes.next().unwrap()
        guard record_bytes(arg) is Some(n) else {
          raise TarUsage(arg + ": Invalid record size")
        }
        guard n % 512UL == 0UL else {
          raise TarUsage("Record size must be a multiple of 512.")
        }
        record_size = n
      }
      _ => ()
    }
  }
  if operation is Some(Create) {
    if parsed.contains("old-style") {
      format = V7
    }
    if parsed.contains("pax-option") && !(format is Pax) {
      raise TarUsage("--pax-option can be used only on POSIX archives")
    }
  }
  headers = { ..headers, format, pax, numeric_owner: numeric, }
  {
    operation,
    headers,
    warnings,
    record_size,
    transforms,
    strip,
    occurrence,
    quoting,
    order,
  }
}

///|
fn ArchiveOptions::record_bytes(self : ArchiveOptions) -> Int32 raise {
  guard self.record_size != 0UL else {
    raise @archivefs.ArchiveError(
      "Invalid value for record_size\ntar: Error is not recoverable: exiting now",
    )
  }
  guard self.record_size <= @archivefs.MAX_BYTES.to_uint64() else {
    raise @archivefs.ArchiveError(
      "record size exceeds the 64 MiB archive limit",
    )
  }
  self.record_size.to_int()
}
