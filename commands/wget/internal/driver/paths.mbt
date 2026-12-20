///|
priv enum FilenameOS {
  Unix
  Windows
  Vms
}

///|
priv enum FilenameCase {
  Preserve
  Lower
  Upper
}

///|
async fn local_path(
  options : Options,
  url : String,
  selected : String?,
) -> String {
  let parsed = @netops.parse_absolute_url(url)
  let file = selected.unwrap_or_else(() => {
    let name = if parsed.path.has_suffix("/") {
      options.page
    } else {
      @netops.remote_name(url)
    }
    match parsed.query {
      Some(query) =>
        name +
        (if options.filename_os is Unix { "?" } else { "@" }) +
        @netops.percent_decode(query)
      None => name
    }
  })
  let file = restricted_name(options, file)
  guard @download.safe_component(file) else {
    raise UsageError("unsafe output name")
  }
  let mut directory = options.prefix.unwrap_or("")
  if directory != "" {
    @fs.mkdir(directory, recursive=true, allow_existing=true)
  }
  if options.directories {
    let components = []
    if options.protocol_dirs {
      components.push(parsed.scheme)
    }
    if options.hosts {
      let endpoint = parsed.endpoint
      components.push(
        if options.filename_os is Windows {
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
      @fs.mkdir(directory, allow_existing=true)
      guard @fs.kind(directory, follow_symlink=false) is Directory else {
        raise UsageError("unsafe output directory")
      }
    }
  }
  @fsops.path_in(directory, file)
}

///|
fn restricted_name(options : Options, input : String) -> String {
  let output = Buffer()
  let digits = if options.filename_case is Lower {
    b"0123456789abcdef"
  } else {
    b"0123456789ABCDEF"
  }
  for b in @utf8.encode(input) {
    let reserved = match options.filename_os {
      Unix => false
      Vms => b < 32 || b is (b'*' | b'?')
      Windows => b is (b'<' | b'>' | b':' | b'"' | b'|' | b'?' | b'*' | b'\\')
    }
    if reserved ||
      b == b'/' ||
      b == 0 ||
      (options.ascii_names && b >= 128) ||
      (options.escape_controls && (b < 32 || b == 127)) {
      output.write_byte(b'%')
      output.write_byte(digits[b.to_int() / 16])
      output.write_byte(digits[b.to_int() % 16])
    } else {
      output.write_byte(
        match options.filename_case {
          Lower if b is (b'A'..<=b'Z') => b + 32
          Upper if b is (b'a'..<=b'z') => b - 32
          _ => b
        },
      )
    }
  }
  @utf8.decode_lossy(output.to_bytes())
}
