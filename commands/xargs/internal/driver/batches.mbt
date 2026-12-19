///|
priv struct BatchReader {
  input : ItemReader
  program : String
  prefix : Array[String]
  prefix_bytes : Int64
  grouping : Grouping
  max_bytes : Int64
  strict_size : Bool
  eof : String?
  no_empty : Bool
  mut pending : (InputItem, Bool)?
  mut emitted : Bool
}

///|
async fn BatchReader::item(self : BatchReader) -> (InputItem, Bool)? {
  if self.pending is Some(item) {
    self.pending = None
    return Some(item)
  }
  guard self.input.next() is Some((bytes, end_line)) else { return None }
  let item = input_item(bytes)
  if self.eof == Some(item.value) {
    self.input.ended = true
    return None
  }
  Some((item, end_line))
}

///|
async fn BatchReader::next(self : BatchReader) -> Array[String]? {
  if self.grouping is Substitute(marker) {
    guard self.item() is Some((item, _)) else { return None }
    let arguments = replace_arguments(self.prefix, marker, item.value)
    if command_size(self.program, arguments) > self.max_bytes {
      raise XargsError("argument list too long")
    }
    return Some(arguments)
  }
  let values : Array[String] = []
  let mut bytes = self.prefix_bytes
  let mut lines = 0
  while self.item() is Some((item, end_line)) {
    if bytes + item.size > self.max_bytes {
      if values.is_empty() {
        raise XargsError(
          "cannot fit single argument within argument list size limit",
        )
      }
      if self.grouping is Lines(_) ||
        (self.strict_size && self.grouping is Arguments(_)) {
        raise XargsError("argument list too long")
      }
      self.pending = Some((item, end_line))
      break
    }
    values.push(item.value)
    bytes += item.size
    if end_line {
      lines += 1
    }
    match self.grouping {
      Arguments(n) if values.length() == n => break
      Lines(n) if lines == n => break
      _ => ()
    }
  }
  if values.is_empty() && (self.emitted || self.no_empty) {
    return None
  }
  self.emitted = true
  Some(if values.is_empty() { self.prefix } else { self.prefix + values })
}

///|
fn stop_on_status(status : Int32) -> Bool {
  status is (124..<=127)
}

///|
async fn run_stream(
  batches : BatchReader,
  max_procs : Int32,
  execute : async (Array[String]) -> ChildOutcome,
  approve~ : async (Array[String]) -> Bool = _ => true,
) -> Int32 {
  let slots = @semaphore.Semaphore(max_procs)
  let mut result = 0
  let mut failure : Error? = None
  let mut producer : @async.Task[Unit]? = None
  @async.with_task_group() <| group => {
    producer = Some(
      group.spawn(() => {
        try {
          while !stop_on_status(result) {
            slots.acquire()
            let mut dispatched = false
            defer (if !dispatched { slots.release() })
            if stop_on_status(result) {
              break
            }
            guard batches.next() is Some(arguments) else { break }
            if !approve(arguments) {
              continue
            }
            group.spawn_bg(() => {
              defer slots.release()
              let status = execute(arguments)
              result = combine_status(result, status)
              if stop_on_status(result) && producer is Some(task) {
                task.cancel()
              }
            })
            dispatched = true
          }
        } catch {
          error => if !stop_on_status(result) { failure = Some(error) }
        }
      }),
    )
  }
  if failure is Some(error) {
    raise error
  }
  result
}
