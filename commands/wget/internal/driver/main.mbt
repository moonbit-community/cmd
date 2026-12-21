///|
priv enum LogDestination {
  LogDisabled
  LogStderr
  LogFile(@fs.File)
}

///|
async fn LogDestination::write(self : LogDestination, text : String) -> Unit {
  match self {
    LogDisabled => ()
    LogStderr => @stdio.stderr.text.write(text)
    LogFile(file) => file.text.write(text)
  }
}

///|
fn LogDestination::close(self : LogDestination) -> Unit {
  match self {
    LogFile(file) => file.close()
    LogDisabled | LogStderr => ()
  }
}

///|
async fn open_log(options : Options) -> LogDestination {
  if options.quiet {
    return LogDisabled
  }
  match options.log_file {
    None => LogStderr
    Some(path) =>
      LogFile(
        @fs.open(
          path,
          mode=WriteOnly,
          append=options.append_log,
          create_mode=if options.append_log {
            OpenOrCreate
          } else {
            CreateOrTruncate
          },
        ),
      )
  }
}

///|
async fn read_url_file(path : String, options : Options) -> Array[String] {
  let text = if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
  let urls : Array[String] = []
  if options.html_input {
    visit_html_links(text, options.base, None, 0, link => {
      if link.target is Some(url) {
        urls.push(url.to_url())
      }
    })
    return urls
  }
  for line in text.split("\n") {
    let value = line.trim().to_owned()
    if value != "" && !value.has_prefix("#") {
      urls.push(
        if options.base is Some(url) {
          @netops.resolve_location(@netops.parse_absolute_url(url), value).to_url()
        } else {
          value
        },
      )
    }
  }
  urls
}

///|
async fn run(
  options : Options,
  lookup_env~ : (String) -> String? = @env.get_env_var,
) -> Int32 {
  if options.version {
    @stdio.stdout.text.write("wget \{MODULE_VERSION}\n")
    return 0
  }
  if options.help {
    @stdio.stdout.text.write(metadata_help())
    return 0
  }
  let log = open_log(options) catch {
    err => {
      @stdio.stderr.text.write("wget: cannot open log file: \{err}\n")
      return 3
    }
  }
  defer log.close()
  let urls = options.urls.copy()
  for input in options.input_files {
    let values = read_url_file(input, options) catch {
      err => {
        log.write("wget: cannot read input file '\{input}': \{err}\n")
        return 3
      }
    }
    urls.append(values)
  }
  if urls.is_empty() {
    log.write("wget: missing URL\nUsage: wget [OPTION]... [URL]...\n")
    return 1
  }
  if options.timestamping && options.output_document is Some(_) {
    log.write(
      "WARNING: timestamping does nothing in combination with -O. See the manual\nfor details.\n\n",
    )
    options.timestamping = false
  }
  if options.continue_download && options.start_pos is Some(_) {
    @stdio.stderr.text.write(
      "Specifying both --start-pos and --continue is not recommended; --continue will be disabled.\n",
    )
    options.continue_download = false
  }
  if options.links is Some(_) &&
    (
      options.output_document is Some(_) ||
      !(options.body is @netops.EmptyBody) ||
      options.spider
    ) {
    log.write("wget: recursive downloads require individual GET output files\n")
    return 1
  }
  if options.output_document is Some(path) && path != "-" {
    if options.no_clobber && @fs.exists(path) {
      return 1
    }
    let file = @fs.open(
      path,
      mode=WriteOnly,
      create_mode=if options.continue_download {
        OpenOrCreate
      } else {
        CreateOrTruncate
      },
    ) catch {
      err => {
        log.write("\{path}: \{err}\n")
        return 3
      }
    }
    file.close()
  }
  let jar = if options.cookies {
    Some(@download.CookieJar::new())
  } else {
    None
  }
  if jar is Some(jar) && options.load_cookies is Some(path) {
    jar.load(path) catch {
      err => log.write("wget: cannot read cookie jar '\{path}': \{err}\n")
    }
  }
  let mut result = 0
  let basic_hosts : Map[String, Bool] = Map([])
  let queue = DownloadQueue::new(urls, recursive=options.links is Some(_))
  let same_origin_only = options.user is Some(_) ||
    options.password is Some(_) ||
    !options.headers.is_empty()
  let files : Map[String, String] = Map([])
  let pages : Map[String, String] = Map([])
  let mut total = 0L
  for index = 0; index < queue.items.length(); index = index + 1 {
    if options.quota > 0L && total >= options.quota {
      break
    }
    let (url, root, depth) = queue.items[index]
    if index > 0 && options.wait_ms > 0 {
      let delay = if options.random_wait && @env.rand(1) is Some(bytes) {
        (options.wait_ms.to_double() *
        (0.5 + bytes[0].to_int().to_double() / 256.0))
        .min(2147483647.0)
        .to_int()
      } else {
        options.wait_ms
      }
      @async.sleep(delay)
    }
    let status = download_one(
      options,
      log,
      url,
      jar,
      basic_hosts~,
      lookup_env~,
      completed=response => {
        total += response.received
        guard response.output_path is Some(path) &&
          response.status >= 200 &&
          response.status < 300 &&
          response.status != 204 else {
          return
        }
        let html = response.headers.any(field => {
          field.name.equal_ignore_ascii_case("content-type") &&
          field.value.to_lower().has_prefix("text/html")
        })
        if options.convert is Some(_) &&
          !options.delete_after &&
          options.output_document is None {
          files[url] = path
          files[response.effective_url] = path
          if html {
            pages[path] = response.effective_url
          } else {
            pages.remove(path)
          }
        }
        if options.links is Some(policy) &&
          (depth < policy.depth || policy.requisites) &&
          html {
          let text = @utf8.decode_lossy(@fs.read_binary(path))
          queue.add_links(
            text,
            response.effective_url,
            policy,
            root~,
            depth~,
            same_origin_only~,
          )
        }
        if options.delete_after && options.output_document is None {
          @fs.remove(path)
        }
      },
    )
    if status != 0 && (result == 0 || status < result) {
      result = status
    }
  }
  if options.convert is Some(conversion) {
    for path, url in pages {
      conversion.rewrite(path, url, files) catch {
        error => {
          log.write(
            "wget: cannot convert links in '" +
            path +
            "': " +
            error.to_string() +
            "\n",
          )
          if result == 0 || result > 3 {
            result = 3
          }
        }
      }
    }
  }
  if jar is Some(jar) && options.save_cookies is Some(path) {
    jar.save(path, include_session=options.keep_session_cookies) catch {
      err => log.write("wget: cannot write cookie jar '\{path}': \{err}\n")
    }
  }
  result
}

///|
pub async fn run_main() -> Unit {
  let metadata_args = @env.args()[1:]
  if metadata_args is ["--version" | "-V"] {
    @stdio.stdout.text.write("wget \{MODULE_VERSION}\n")
    return
  }
  if metadata_args is ["--help" | "-h"] {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let options = parse_options(configured_arguments(@env.args()[1:])) catch {
    ShowUsage => {
      @stdio.stderr.text.write(
        "Usage: wget [OPTION]... [URL]...\n\nTry `wget --help' for more options.\n",
      )
      @env.exit(2)
      return
    }
    InvocationError(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(1)
      return
    }
    UsageError(message) => {
      @stdio.stderr.text.write("wget: \{message}\n")
      @env.exit(2)
      return
    }
    ConfigError(status, message) => {
      @stdio.stderr.text.write("wget: " + message + "\n")
      @env.exit(status)
      return
    }
    error => {
      @stdio.stderr.text.write("wget: " + error.to_string() + "\n")
      @env.exit(2)
      return
    }
  }
  let status = run(options)
  if status != 0 {
    @env.exit(status)
  }
}
