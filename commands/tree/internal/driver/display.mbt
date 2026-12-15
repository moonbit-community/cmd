///|
priv struct DateDisplay {
  changed : Bool
  format : String?
  now : Int64
  mut zone : @time_zone.Zone?
}

///|
async fn TreeNode::date_text(self : TreeNode, options : TreeOptions) -> String? {
  guard self.time is Some(seconds) && options.date is Some(date) else {
    return None
  }
  let zone = match date.zone {
    Some(zone) => zone
    None => {
      let zone = @time_zone.load(fallback_utc=true)
      date.zone = Some(zone)
      zone
    }
  }
  let format = match date.format {
    Some(format) => format
    None => {
      // tree treats six 31-day months as the recent-file window.
      let recent = 6L * 31L * 86400L
      if seconds > date.now || date.now - seconds > recent {
        "%b %e  %Y"
      } else {
        "%b %e %R"
      }
    }
  }
  Some(
    @time_zone.format(
      zone.at_unix(seconds),
      format,
      abbreviation?=if format.contains("%Z") {
        Some(zone.abbreviation(seconds))
      } else {
        None
      },
    ),
  ) catch {
    @time_zone.FormatError(msg) => raise TreeError(msg)
    error =>
      raise TreeError(
        "cannot format time of '" + self.path + "': " + error.to_string(),
      )
  }
}

///|
priv struct TreeColors {
  codes : Map[String, String]
  suffixes : Array[(String, String)]
}

///|
priv struct TreeOutput {
  pending : @buffer.Buffer
  send : async (Bytes) -> Unit
}

///|
fn TreeOutput::new(send : async (Bytes) -> Unit) -> TreeOutput {
  { pending: @buffer.Buffer(), send, }
}

///|
async fn TreeOutput::flush(self : TreeOutput) -> Unit {
  if !self.pending.is_empty() {
    (self.send)(self.pending.to_bytes())
    self.pending.reset()
  }
}

///|
async fn TreeOutput::write(self : TreeOutput, text : String) -> Unit {
  self.pending.write_string_utf8(text)
  if self.pending.length() >= 65536 {
    self.flush()
  }
}

///|
fn tree_colors(force : Bool) -> TreeColors? {
  if !force || @env.get_env_var("TERM") is None {
    return None
  }
  let value = @env.get_env_var("TREE_COLORS").unwrap_or_else(() => {
    @env.get_env_var("LS_COLORS").unwrap_or("")
  })
  let value = if value == "" {
    "no=00:rs=0:fi=00:di=01;34:ln=01;36:pi=40;33:so=01;35:bd=40;33;01:cd=40;33;01:or=40;31;01:ex=01;32"
  } else {
    value
  }
  let codes : Map[String, String] = Map([])
  let suffixes : Array[(String, String)] = []
  for field in value.split(":") {
    let parts = field.split("=").filter(part => !part.is_empty()).collect()
    if parts.length() < 2 {
      continue
    }
    let key = parts[0].to_owned()
    let sequence = parts[1].to_owned()
    if key.has_prefix("*") {
      suffixes.push((key[1:].to_owned(), sequence))
    } else {
      codes[key] = sequence
    }
  }
  suffixes.rev_in_place()
  if !codes.contains("lc") {
    codes["lc"] = "\u001b["
  }
  if !codes.contains("rc") {
    codes["rc"] = "m"
  }
  if !codes.contains("rs") {
    codes["rs"] = "0"
  }
  if !codes.contains("ec") {
    codes["ec"] = codes["lc"] + codes["rs"] + codes["rc"]
  }
  Some({ codes, suffixes, })
}

///|
fn require_color_kind(
  kind : @fs.FileKind,
  colors : TreeColors,
) -> Unit raise TreeError {
  if kind == SymLink && colors.codes.get("ln") == Some("target") {
    raise TreeError("TREE_COLORS ln=target requires following symbolic links")
  }
  let selectors = match kind {
    Regular => ["su", "sg", "ex"]
    Directory => ["tw", "ow", "st"]
    _ => []
  }
  let unknown = selectors.filter(selector => colors.codes.contains(selector))
  if !unknown.is_empty() {
    raise TreeError(
      "color selectors " +
      unknown.join(",") +
      " require unavailable raw mode bits; omit these TREE_COLORS selectors",
    )
  }
}

///|
fn tree_color(
  kind : @fs.FileKind,
  name : String,
  colors : TreeColors,
) -> String? {
  if kind == Regular {
    for (suffix, sequence) in colors.suffixes {
      if name.has_suffix(suffix) {
        return Some(sequence)
      }
    }
  }
  let code = match kind {
    Directory => "di"
    Regular => "fi"
    SymLink => "ln"
    Pipe => "pi"
    Socket => "so"
    BlockDevice => "bd"
    CharDevice => "cd"
    _ => "no"
  }
  colors.codes.get(code)
}

///|
fn write_name(out : StringBuilder, value : String, opts : TreeOptions) -> Unit {
  if opts.quote_names {
    out.write_char('"')
  }
  if opts.raw_names {
    out.write_string(value)
  } else if opts.name_locale == Utf8 {
    for c in value {
      if c.is_printable() {
        out.write_char(c)
      } else if opts.question_names {
        out.write_char('?')
      } else {
        write_octal(out, c.to_int())
      }
    }
  } else {
    for byte in @utf8.encode(value) {
      let escape = match byte {
        7 => Some('a')
        8 => Some('b')
        9 => Some('t')
        10 => Some('n')
        11 => Some('v')
        12 => Some('f')
        13 => Some('r')
        b'\\' => Some('\\')
        b'"' if opts.quote_names => Some('"')
        b' ' if !opts.quote_names => Some(' ')
        _ => None
      }
      match escape {
        Some(c) => {
          out.write_char('\\')
          out.write_char(c)
        }
        None if byte >= 32 && byte < 127 =>
          out.write_char(byte.to_int().unsafe_to_char())
        None if opts.question_names => out.write_char('?')
        None => write_octal(out, byte.to_int())
      }
    }
  }
  if opts.quote_names {
    out.write_char('"')
  }
}

///|
fn write_octal(out : StringBuilder, code : Int32) -> Unit {
  out.write_char('\\')
  let digits = code.to_string(radix=8)
  for _ in digits.length()..<3 {
    out.write_char('0')
  }
  out.write_string(digits)
}

///|
fn left_pad(value : String, width : Int32) -> String {
  " ".repeat((width - value.length()).max(0)) + value
}

///|
fn size_text(size : Int64, style : SizeStyle) -> String {
  if style == ExactSize {
    return " " + left_pad(size.to_string(), 11)
  }
  let base = if style == SiSize { 1000L } else { 1024L }
  let mut reduced = size
  let mut index = if size < base { 0 } else { 1 }
  while reduced >= base * base {
    reduced /= base
    index += 1
  }
  if index == 0 {
    return " " + left_pad(reduced.to_string(), 4)
  }
  let number = Float::from_int64(reduced) / Float::from_int64(base)
  let precision = if (reduced + 52L) / base >= 10L { 0 } else { 1 }
  let text = human_decimal(number, precision)
  let units = if style == SiSize { "dkMGTPEZY" } else { "BKMGTPEZY" }
  " " + left_pad(text, 3) + units[index:index + 1].to_owned()
}

///|
// psize only formats positive float32 quotients below 1024 to 0 or 1 decimals.
fn human_decimal(value : Float, precision : Int32) -> String {
  let bits = value.reinterpret_as_uint()
  let significant = ((bits & 0x7FFFFFU) | 0x800000U).to_uint64()
  let scaled = significant * (if precision == 1 { 10UL } else { 1UL })
  let divisor = 1UL << (150 - ((bits >> 23) & 0xFFU).reinterpret_as_int())
  let mut rounded = scaled / divisor
  let remainder = scaled % divisor
  if remainder * 2UL > divisor ||
    (remainder * 2UL == divisor && rounded % 2UL != 0UL) {
    rounded += 1UL
  }
  if precision == 0 {
    rounded.to_string()
  } else {
    (rounded / 10UL).to_string() + "." + (rounded % 10UL).to_string()
  }
}

///|
fn node_note(node : TreeNode, options : TreeOptions, root : Bool) -> String? {
  match node.detail {
    Limited(_) if root && (options.prune || options.disk_usage) =>
      Some("error opening dir")
    Limited(count) =>
      Some("\{count} entries exceeds filelimit, not opening dir")
    OpenError | Missing => Some("error opening dir")
    _ => None
  }
}

///|
priv struct Hyperlink {
  scheme : String
  authority : String?
}

///|
async fn Hyperlink::prefix(self : Hyperlink, root : String) -> String {
  let host = match self.authority {
    Some(".") => ""
    Some(host) => host
    None => @procfs.kernel_field(Node) catch { _ => "localhost" }
  }
  let path = @fs.realpath(root) catch {
    _ => raise TreeError("cannot resolve '" + root + "'")
  }
  let absolute = if @async.platform is Windows {
    "/" + path.replace_all(old="\\", new="/")
  } else {
    path
  }
  "\u001b]8;;" +
  self.scheme +
  url_path(host, terminal=true) +
  url_path(absolute, terminal=true) +
  "/"
}

///|
async fn write_text_label(
  node : TreeNode,
  options : TreeOptions,
  root : Bool,
  link : String?,
  out : StringBuilder,
) -> Unit {
  let sequence = match options.colors {
    Some(colors) =>
      tree_color(node.kind, if root { "" } else { node.name }, colors)
    None => None
  }
  let close = "\u001b]8;;\u001b\\"
  if link is Some(open) {
    out.write_string(open)
  }
  if sequence is Some(sequence) && options.colors is Some(colors) {
    out.write_string(colors.codes["lc"] + sequence + colors.codes["rc"])
  }
  write_name(out, node_label(node, options, root), options)
  if sequence is Some(_) && options.colors is Some(colors) {
    out.write_string(colors.codes["ec"])
  }
  if link is Some(_) {
    out.write_string(close)
  }
  if options.classify && !(node.detail is Target(_)) {
    match node.kind {
      Directory if !options.directories_only => out.write_char('/')
      SymLink if root => out.write_char('@')
      Socket => out.write_char('=')
      Pipe => out.write_char('|')
      Regular if root || options.input is Filesystem =>
        if (@fs.can_execute(node.path) catch {
            _ =>
              raise TreeError(
                "cannot check executable status of '\{node.path}'",
              )
          }) {
          out.write_char('*')
        }
      _ => ()
    }
  }
  if node.detail is Target(target) {
    out.write_string(" -> ")
    if link is Some(open) {
      out.write_string(open)
    }
    write_name(out, target, options)
    if link is Some(_) {
      out.write_string(close)
    }
  }
  if node_note(node, options, root) is Some(note) {
    out.write_string("  [" + note + "]")
  }
}
