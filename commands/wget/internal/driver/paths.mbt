///|
async fn local_path(
  options : Options,
  url : String,
  selected : String?,
) -> String {
  let parsed = @netops.parse_absolute_url(url)
  let file = selected.unwrap_or_else(() => {
    if parsed.path.has_suffix("/") {
      options.page
    } else {
      @netops.remote_name(url)
    }
  })
  let file = restricted_name(options, file)
  guard @download.safe_component(file) else {
    raise UsageError("unsafe output name")
  }
  let mut directory = options.prefix.unwrap_or("")
  if directory != "" {
    @fs.mkdir(directory, recursive=true, allow_exist=true)
  }
  if options.directories {
    let components = []
    if options.protocol_dirs {
      components.push(parsed.scheme)
    }
    if options.hosts {
      let endpoint = parsed.endpoint
      components.push(
        if @async.platform is Windows {
          endpoint.replace_all(old=":", new="+")
        } else {
          endpoint
        },
      )
    }
    let dirs = parsed.path.split("/").to_array()
    let mut cut = options.cut
    for part in dirs[:dirs.length() - 1] {
      if part == "" {
        continue
      }
      if cut > 0 {
        cut -= 1
        continue
      }
      components.push(@netops.percent_decode(part.to_owned()))
    }
    for component in components {
      let component = restricted_name(options, component)
      guard @download.safe_component(component) else {
        raise UsageError("unsafe output directory")
      }
      directory = @fsops.path_in(directory, component)
      @fs.mkdir(directory, allow_exist=true)
      guard @fs.kind(directory, follow_symlink=false) is Directory else {
        raise UsageError("unsafe output directory")
      }
    }
  }
  @fsops.path_in(directory, file)
}

///|
fn restricted_name(options : Options, input : String) -> String {
  if options.filename_rules.is_empty() {
    return input
  }
  let mut name = input
  for rule in options.filename_rules {
    if rule == "lower" {
      name = name.to_lower()
    }
    if rule == "upper" {
      name = name.to_upper()
    }
  }
  let windows = options.filename_rules.contains("windows")
  let ascii = options.filename_rules.contains("ascii")
  let controls = !options.filename_rules.contains("nocontrol")
  let output = Buffer()
  let digits = b"0123456789ABCDEF"
  for b in @utf8.encode(name) {
    if (ascii && b >= 128) ||
      (controls && (b < 32 || b == 127)) ||
      (windows && b is (b'<' | b'>' | b':' | b'"' | b'|' | b'?' | b'*')) {
      output.write_byte(b'%')
      output.write_byte(digits[b.to_int() / 16])
      output.write_byte(digits[b.to_int() % 16])
    } else {
      output.write_byte(b)
    }
  }
  @utf8.decode_lossy(output.to_bytes())
}
