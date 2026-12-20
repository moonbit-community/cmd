///|
priv struct LinkPolicy {
  depth : Int32
  requisites : Bool
  relative : Bool
  https : Bool
  span : Bool
  parent : Bool
  domains : Array[String]
  excluded : Array[String]
  accept_re : @bytere.Pattern?
  reject_re : @bytere.Pattern?
  accept : Array[@fswalk.Glob]
  reject : Array[@fswalk.Glob]
  include_dirs : Array[@fswalk.Glob]
  exclude_dirs : Array[@fswalk.Glob]
  follow_tags : Array[String]
  ignore_tags : Array[String]
}

///|
fn link_policy(parsed : @args.ParsedArgs) -> LinkPolicy? raise UsageError {
  let requisites = enabled(parsed, "page-requisites")
  let recursive = enabled(parsed, "recursive") || enabled(parsed, "mirror")
  let level = match parsed.last_value("level") {
    Some("inf") => 0
    Some(value) => parse_nonnegative(value, "--level")
    None => if enabled(parsed, "mirror") { 0 } else { 5 }
  }
  guard parsed.last_value("regex-type").unwrap_or("posix").to_lower() == "posix" else {
    raise UsageError("only POSIX regular expressions are available")
  }
  fn regex(name : String) -> @bytere.Pattern? raise UsageError {
    guard parsed.last_value(name) is Some(value) else { return None }
    Some(
      @bytere.compile_posix(
        value,
        extended=true,
        ignore_case=enabled(parsed, "ignore-case"),
      ) catch {
        _ => raise UsageError("invalid --" + name + " pattern")
      },
    )
  }
  let accept_re = regex("accept-regex")
  let reject_re = regex("reject-regex")
  if !recursive && !requisites {
    return None
  }
  fn list(name : String) -> Array[String] {
    parsed
    .values(name)
    .iter()
    .flat_map(s => s.split(",").map(v => v.trim().to_owned()))
    .filter(s => s != "")
    .to_array()
  }
  fn patterns(name : String, directory : Bool) -> Array[@fswalk.Glob] {
    list(name).map(s => {
      let pattern = if directory ||
        s.contains("*") ||
        s.contains("?") ||
        s.contains("[") {
        s
      } else {
        "*" + s
      }
      @fswalk.Glob::compile(pattern, insensitive=enabled(parsed, "ignore-case"))
    })
  }
  fn domains(name : String) -> Array[String] {
    list(name).map(d => d.trim_start(chars=".").to_lower().to_owned())
  }
  Some({
    depth: if !recursive {
      0
    } else if level == 0 {
      2147483647
    } else {
      level
    },
    requisites,
    relative: enabled(parsed, "relative"),
    https: enabled(parsed, "https-only"),
    span: enabled(parsed, "span-hosts"),
    parent: parsed.last_occurrence(["no-parent", "parent"]) != Some("no-parent"),
    domains: domains("domains"),
    excluded: domains("exclude-domains"),
    accept_re,
    reject_re,
    accept: patterns("accept", false),
    reject: patterns("reject", false),
    include_dirs: patterns("include-directories", true),
    exclude_dirs: patterns("exclude-directories", true),
    follow_tags: list("follow-tags"),
    ignore_tags: list("ignore-tags"),
  })
}

///|
fn LinkPolicy::allows(
  self : LinkPolicy,
  root : @netops.ParsedUrl,
  url : @netops.ParsedUrl,
  target : String,
) -> Bool {
  if self.https && url.scheme != "https" {
    return false
  }
  let host = url.host.to_lower()
  if !self.span && host != root.host.to_lower() {
    return false
  }
  fn matches(domain : String) -> Bool {
    host == domain || host.has_suffix("." + domain)
  }
  if self.excluded.any(matches) ||
    (!self.domains.is_empty() && !self.domains.any(matches)) {
    return false
  }
  if !self.parent {
    let prefix = root.path[:root.path.rev_find("/").unwrap_or(0) + 1]
    if !url.path.has_prefix(prefix) {
      return false
    }
  }
  if self.accept_re is Some(re) && !re.is_match(target) {
    return false
  }
  if self.reject_re is Some(re) && re.is_match(target) {
    return false
  }
  if !self.include_dirs.is_empty() || !self.exclude_dirs.is_empty() {
    let directory = @fsops.dirname(url.path)
    if self.exclude_dirs.any(p => p.matches(directory)) ||
      (
        !self.include_dirs.is_empty() &&
        !self.include_dirs.any(p => p.matches(directory))
      ) {
      return false
    }
  }
  if self.accept.is_empty() && self.reject.is_empty() {
    return true
  }
  let name = @fsops.basename(url.path)
  !self.reject.any(p => p.matches(name)) &&
  (
    self.accept.is_empty() ||
    self.accept.any(p => p.matches(name)) ||
    url.path.has_suffix("/") ||
    name.has_suffix(".html")
  )
}

///|
priv struct DownloadQueue {
  items : Array[(String, String, Int32)]
  scheduled : Set[String]
}

///|
fn DownloadQueue::new(
  urls : ArrayView[String],
  recursive~ : Bool,
) -> DownloadQueue {
  let queue : DownloadQueue = { items: [], scheduled: Set([]), }
  for url in urls {
    if !recursive || queue.scheduled.insert_and_check(url) {
      queue.items.push((url, url, 0))
    }
  }
  queue
}

///|
fn DownloadQueue::add_links(
  self : DownloadQueue,
  text : String,
  base : String,
  policy : LinkPolicy,
  root~ : String,
  depth~ : Int32,
  same_origin_only~ : Bool,
) -> Unit raise {
  let start = @netops.parse_absolute_url(root)
  let origin = if same_origin_only { Some(start.origin_key()) } else { None }
  visit_html_links(text, Some(base), Some(policy), depth, link => {
    guard link.target is Some(parsed) else { return }
    let target = parsed.to_url()
    if self.scheduled.contains(target) || !policy.allows(start, parsed, target) {
      return
    }
    if origin is Some(key) && parsed.origin_key() != key {
      return
    }
    self.scheduled.insert(target)
    self.items.push((target, root, depth + 1))
  })
}

///|
priv struct HtmlLink {
  start : Int32
  end : Int32
  target : @netops.ParsedUrl?
}

///|
fn visit_html_links(
  text : String,
  base : String?,
  policy : LinkPolicy?,
  depth : Int32,
  visit : (HtmlLink) -> Unit raise,
) -> Unit raise {
  let mut origin = match base {
    Some(value) => Some(@netops.parse_absolute_url(value)) catch { _ => return }
    None => None
  }
  let mut i = 0
  fn space(c : UInt16) -> Bool {
    c is (' ' | '\t' | '\n' | '\r' | '\u000c')
  }
  while i < text.length() {
    guard text[i:].find("<") is Some(pos) else { break }
    i += pos + 1
    if text[i:].has_prefix("!--") {
      guard text[i:].find("-->") is Some(end) else { break }
      i += end + 3
      continue
    }
    let start = i
    while i < text.length() && text[i] is ('A'..<='Z' | 'a'..<='z' | '0'..<='9') {
      i += 1
    }
    let tag = text[start:i].to_lower().to_owned()
    if tag == "" {
      continue
    }
    while i < text.length() && text[i] != '>' && text[i] != '<' {
      if space(text[i]) || text[i] == '/' {
        i += 1
        continue
      }
      let begin = i
      while i < text.length() &&
            !space(text[i]) &&
            !(text[i] is ('=' | '>' | '<')) {
        i += 1
      }
      let attr = text[begin:i].to_lower()
      while i < text.length() && space(text[i]) {
        i += 1
      }
      if i == text.length() || text[i] != '=' {
        continue
      }
      i += 1
      while i < text.length() && space(text[i]) {
        i += 1
      }
      if i == text.length() {
        break
      }
      let quote = text[i]
      let quoted = quote is ('\'' | '"')
      if quoted {
        i += 1
      }
      let offset = i
      while i < text.length() &&
            (if quoted {
              text[i] != quote
            } else {
              text[i] != '>' && !space(text[i])
            }) {
        i += 1
      }
      let end = i
      let link = text[offset:i]
        .trim()
        .to_owned()
        .replace_all(old="&amp;", new="&")
      if quoted && i < text.length() {
        i += 1
      }
      let embedded = (
          attr == "src" &&
          tag
          is ("img"
          | "script"
          | "source"
          | "iframe"
          | "audio"
          | "video"
          | "input")
        ) ||
        (attr == "href" && tag == "link")
      if !embedded && !(attr == "href" && tag is ("a" | "area" | "base")) {
        continue
      }
      if link == "" || link.has_prefix("#") {
        continue
      }
      if policy is Some(p) && tag != "base" {
        if p.ignore_tags.contains(tag) ||
          (!p.follow_tags.is_empty() && !p.follow_tags.contains(tag)) {
          continue
        }
        if depth >= p.depth && !(p.requisites && embedded) {
          continue
        }
        if p.relative && (link.contains("://") || link.has_prefix("//")) {
          continue
        }
      }
      let url = try {
        if origin is Some(value) {
          @netops.resolve_location(value, link)
        } else {
          @netops.parse_absolute_url(link)
        }
      } catch {
        _ => continue
      }
      if url.user_info is Some(_) {
        continue
      }
      if tag == "base" {
        origin = Some(url)
        visit({ start: offset, end, target: None, })
      } else {
        visit({ start: offset, end, target: Some(url), })
      }
    }
  }
}

///|
priv struct LinkConversion {
  file_only : Bool
  backup : Bool
}

///|
fn local_href(path : String) -> String {
  let encoded = Buffer()
  let digits = b"0123456789ABCDEF"
  for b in @utf8.encode(path) {
    if b
      is (b'a'..<=b'z'
      | b'A'..<=b'Z'
      | b'0'..<=b'9'
      | b'/'
      | b'.'
      | b'_'
      | b'-'
      | b'~') {
      encoded.write_byte(b)
    } else {
      encoded.write_byte(b'%')
      encoded.write_byte(digits[b.to_int() / 16])
      encoded.write_byte(digits[b.to_int() % 16])
    }
  }
  @utf8.decode_lossy(encoded.to_bytes())
}

///|
/// Local names become final only after redirects, extension changes and collisions.
async fn LinkConversion::rewrite(
  self : LinkConversion,
  path : String,
  url : String,
  files : Map[String, String],
) -> Unit {
  let source = @fs.read_binary(path)
  let text = @utf8.decode(source)
  let converted = StringBuilder()
  let mut cursor = 0
  visit_html_links(text, Some(url), None, 0, link => {
    let original = text[link.start:link.end]
    let (raw, fragment) = match original.find("#") {
      Some(n) => (original[:n], original[n:].to_owned())
      None => (original, "")
    }
    let value = match link.target {
      None => ""
      Some(parsed) => {
        let target = parsed.to_url()
        let href = match files.get(target) {
          Some(file) if self.file_only => {
            let prefix = raw[:raw.rev_find("/").unwrap_or(-1) + 1]
            prefix.to_owned() + local_href(@fsops.basename(file))
          }
          Some(file) =>
            local_href(@pathresolve.relative_path(file, @fsops.dirname(path)))
          None =>
            target
            .replace_all(old="&", new="&amp;")
            .replace_all(old="\"", new="&quot;")
            .replace_all(old="'", new="&#39;")
        }
        href + fragment
      }
    }
    if value[:] != original {
      converted.write_view(text[cursor:link.start])
      converted.write_string(value)
      cursor = link.end
    }
  })
  if cursor == 0 {
    return
  }
  converted.write_view(text[cursor:])
  let temporary = path + ".tmp-" + @async.now().to_string()
  let output = @fsops.open_output(temporary, CreateNew)
  errdefer @fsops.remove_file_if_exists(temporary)
  {
    defer output.close()
    output.text.write(converted.to_string())
  }
  if self.backup {
    @fs.write_binary(path + ".orig", source, create_mode=CreateNew)
  }
  @fs.rename(temporary, path, replace=true)
}
