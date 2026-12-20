///|
priv enum OutputName {
  Stdout
  Discard
  Named(String)
  RemoteAs(String)
  Remote
}

///|
priv suberror OutputSetupError {
  OutputSetupError(String)
  RemoteNameError(Int32, String)
}

///|
async fn output_setup_failure(
  options : Options,
  code : Int32,
  detail : String,
  reason : String,
) -> Int32 {
  if options.global.report_errors() {
    config_diagnostic(detail)
    @stdio.stderr.text.write("curl: (\{code}) \{reason}\n")
  }
  code
}

///|
async fn create_output_parents(path : String) -> Unit {
  let windows = @async.platform is Windows
  fn separator(c : UInt16) -> Bool {
    c == '/' || (windows && c == '\\')
  }
  for i in 1..<path.length() {
    if !separator(path[i]) ||
      separator(path[i - 1]) ||
      (windows && i == 2 && path[1] == ':') {
      continue
    }
    let parent = path[:i].to_owned()
    @fs.mkdir(@platform.normalize_input_separators(parent), permission=0o750) catch {
      @os_error.OsError(AlreadyExists | AccessDenied, ..) => ()
      @os_error.OsError(_, raw_code=code, ..) => {
        // The released async API exposes raw errno on Unix and Win32 error codes on Windows.
        let detail = match (@async.platform, code) {
          (Linux, 36) | (MacOS, 63) | (Windows, 206) =>
            "The directory name \{parent} is too long"
          (Linux | MacOS, 30) | (Windows, 19) =>
            "\{parent} resides on a read-only file system"
          (Linux | MacOS, 28) | (Windows, 39 | 112) =>
            "No space left on the file system that would contain the directory \{parent}"
          (Linux, 122) | (MacOS, 69) | (Windows, 1295) =>
            "Cannot create directory \{parent} because you exceeded your quota"
          _ => "Error creating directory \{parent}"
        }
        raise OutputSetupError(detail)
      }
      err => raise err
    }
  }
}

///|
async fn output_for(
  options : Options,
  url : String,
  index : Int32,
  slot? : OutputName,
) -> @download.TransferOutput? {
  let (name, disposition) = match
    slot.unwrap_or_else(() => options.outputs.get(index).unwrap_or(Stdout)) {
    Stdout | Named("-") => return Some(@download.StandardOutput)
    Discard => return Some(@download.DiscardOutput)
    Named(path) => (path, false)
    RemoteAs(path) => (path, options.remote_header_name)
    Remote => {
      let name = @download.remote_filename(url) catch {
        @netops.TransferError(kind=UnsupportedProtocol, ..) =>
          raise RemoteNameError(1, "Unsupported protocol")
        @netops.TransferError(kind=InvalidUrl, ..)
        | @download.FileTransferError(3, _) =>
          raise RemoteNameError(
            3, "URL using bad/illegal format or missing URL",
          )
        err => raise err
      }
      if name is None && !options.global.silent {
        @stdio.stderr.text.write(
          "Warning: No remote filename, uses \"curl_response\"\n",
        )
      }
      (name.unwrap_or("curl_response"), options.remote_header_name)
    }
  }
  let path = match options.output_dir {
    Some(dir) => dir + "/" + name
    None => name
  }
  if options.create_dirs {
    create_output_parents(path)
  }
  if options.skip_existing {
    try {
      ignore(
        @fs.kind(
          @platform.normalize_input_separators(path),
          follow_symlink=true,
        ),
      )
      return None
    } catch {
      @os_error.OsError(_, ..) => ()
      err => raise err
    }
  }
  Some(
    @download.FileOutput(
      path~,
      mode=options.file_mode,
      content_disposition=disposition,
      remove_on_error=options.remove_on_error,
    ),
  )
}

///|
fn transfer_outputs(
  parsed : @args.ParsedArgs,
  from_list~ : Set[Int32],
) -> Array[OutputName] {
  let outputs : Array[OutputName] = []
  let files = parsed.values("output").iter()
  let mut remote_all = DEFAULT_REMOTE_NAME
  fn ensure_slot(index : Int32) -> Unit {
    if outputs.length() == index {
      outputs.push(if remote_all { Remote } else { Stdout })
    }
  }
  // The command adapter represents positional URLs as --url in argument order.
  // Direct parser callers can also supply ordinary operands.
  for i in 0..<parsed.operands.length() {
    ensure_slot(i)
  }
  let mut url_index = parsed.operands.length()
  let mut upload_index = 0
  let mut output_index = 0
  for name in parsed.order {
    match name {
      "remote-name-all" => remote_all = true
      "no-remote-name-all" => remote_all = false
      "url" => {
        ensure_slot(url_index)
        if from_list.contains(url_index) {
          outputs[url_index] = match outputs[url_index] {
            Stdout => Remote
            Named(path) => RemoteAs(path)
            other => other
          }
        }
        url_index += 1
      }
      "upload-file" => {
        ensure_slot(upload_index)
        upload_index += 1
      }
      "no-remote-name" if !remote_all => ()
      "output"
      | "remote-name"
      | "no-remote-name"
      | "out-null"
      | "no-out-null" => {
        ensure_slot(output_index)
        outputs[output_index] = match name {
          "output" => Named(files.next().unwrap())
          "remote-name" => Remote
          "no-remote-name" => Stdout
          _ => Discard
        }
        output_index += 1
      }
      _ => ()
    }
  }
  outputs
}
