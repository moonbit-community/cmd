///|
priv enum HeaderDump {
  StandardOutput
  StandardError
  File(@fs.File)
}

///|
async fn HeaderDump::open(path : String, create_dirs : Bool) -> HeaderDump {
  match path {
    "-" => StandardOutput
    "%" => StandardError
    _ => {
      if create_dirs {
        create_output_parents(path)
      }
      File(
        @fs.open(
          @platform.normalize_input_separators(path),
          mode=WriteOnly,
          append=true,
          create_mode=CreateOrTruncate,
          permission=0o666,
        ) catch {
          @os_error.OsError(_, ..) =>
            raise OutputSetupError("Failed to open " + path)
          err => raise err
        },
      )
    }
  }
}

///|
async fn HeaderDump::write(self : HeaderDump, raw : Bytes) -> Unit {
  try {
    match self {
      StandardOutput => @stdio.stdout.write(raw)
      StandardError => @stdio.stderr.write(raw)
      File(file) => file.write(raw)
    }
  } catch {
    _ =>
      raise @netops.transfer_error(
        OutputFailure,
        "Failed writing received data to disk/application",
      )
  }
}

///|
fn HeaderDump::close(self : HeaderDump) -> Unit {
  if self is File(file) {
    file.close()
  }
}
