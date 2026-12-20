///|
async fn observe_transfer(
  log : LogDestination,
  interactive : Bool,
  label : String,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    @download.Redirected(status~, to~, ..) =>
      log.write("Location: \{to} [following HTTP \{status}]\n")
    @download.ResponseStarted(status~, reason~, content_length~, ..) => {
      log.write("HTTP request sent, awaiting response... \{status} \{reason}\n")
      match content_length {
        Some(length) => log.write("Length: \{length}\nSaving to: '\{label}'\n")
        None => log.write("Length: unspecified\nSaving to: '\{label}'\n")
      }
    }
    @download.Progress(received~, content_length~) if interactive =>
      log.write(progress_text(label, received, content_length))
    @download.Completed(received~, ..) => {
      if interactive {
        log.write("\n")
      }
      log.write("'\{label}' saved [\{received}]\n")
    }
    _ => ()
  }
}

///|
async fn observe_probe(
  log : LogDestination,
  event : @download.TransferEvent,
) -> Unit {
  match event {
    @download.Redirected(status~, to~, ..) =>
      log.write("Location: \{to} [following HTTP \{status}]\n")
    @download.ResponseStarted(status~, reason~, content_length~, headers~, ..) => {
      log.write("HTTP request sent, awaiting response... \{status} \{reason}\n")
      if status >= 200 && status < 300 {
        let format = headers
          .iter()
          .find_first(field => field.name.to_lower() == "content-type")
          .map(field => {
            " [" +
            field.value.split(";").next().unwrap().trim().to_owned() +
            "]"
          })
          .unwrap_or("")
        let length = content_length
          .map(n => n.to_string())
          .unwrap_or("unspecified")
        log.write("Length: " + length + format + "\n")
      }
    }
    _ => ()
  }
}

///|
fn progress_text(
  label : String,
  received : Int64,
  content_length : Int64?,
) -> String {
  let detail = match content_length {
    Some(total) if total > 0L => {
      let percent = (received.to_double() * 100.0 / total.to_double())
        .clamp(min=0.0, max=100.0)
        .to_int()
      "\{percent}% [\{received}/\{total}]"
    }
    _ => "\{received} bytes"
  }
  "\r\{label} \{detail}\u{1b}[K"
}
