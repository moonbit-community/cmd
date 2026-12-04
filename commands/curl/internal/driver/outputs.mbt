///|
priv enum OutputName {
  Stdout
  Discard
  Named(String)
  Remote
}

///|
fn transfer_outputs(parsed : @cli.ParsedArgs) -> Array[OutputName] {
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
          "output" =>
            match files.next().unwrap() {
              "-" => Stdout
              path => Named(path)
            }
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
