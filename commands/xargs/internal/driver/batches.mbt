///|
priv struct BatchReader {
  input : ItemReader
  program : String
  prefix : Array[String]
  prefix_bytes : Int64
  max_args : Int32
  max_lines : Int32
  max_bytes : Int64
  strict_size : Bool
  replace : String?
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
  if self.replace is Some(marker) {
    guard self.item() is Some((item, _)) else { return None }
    let arguments = replace_arguments(self.prefix, marker, item.value)
    if @process.argument_bytes(self.program) +
      @process.arguments_bytes(arguments) >
      self.max_bytes {
      raise XargsError("argument list too long")
    }
    self.emitted = true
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
      if self.max_lines > 0 || (self.strict_size && self.max_args > 0) {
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
    if (self.max_args > 0 && values.length() == self.max_args) ||
      (self.max_lines > 0 && lines == self.max_lines) {
      break
    }
  }
  if values.is_empty() {
    return self.empty()
  }
  self.emitted = true
  Some(self.prefix + values)
}

///|
fn BatchReader::empty(self : BatchReader) -> Array[String]? {
  if self.emitted || self.no_empty {
    return None
  }
  self.emitted = true
  Some(self.prefix)
}

///|
fn stop_on_status(status : Int32) -> Bool {
  status == 124 || status == 125 || status == 126 || status == 127
}

///|
async fn run_stream(
  batches : BatchReader,
  max_procs : Int32,
  execute : async (Array[String]) -> ChildOutcome,
  approve~ : async (Array[String]) -> Bool = _ => true,
) -> Int32 {
  let slots = @semaphore.Semaphore(max_procs)
  let result = Ref(0)
  let failure : Ref[Error?] = Ref(None)
  let producer : Ref[@async.Task[Unit]?] = Ref(None)
  @async.with_task_group() <| group => {
    producer.val = Some(
      group.spawn(() => {
        try {
          while !stop_on_status(result.val) {
            slots.acquire()
            let mut dispatched = false
            defer (if !dispatched { slots.release() })
            if stop_on_status(result.val) {
              break
            }
            guard batches.next() is Some(arguments) else { break }
            if !approve(arguments) {
              continue
            }
            group.spawn_bg(() => {
              defer slots.release()
              let status = execute(arguments)
              result.val = combine_status(result.val, status)
              if stop_on_status(result.val) && producer.val is Some(task) {
                task.cancel()
              }
            })
            dispatched = true
          }
        } catch {
          error => if !stop_on_status(result.val) { failure.val = Some(error) }
        }
      }),
    )
  }
  if failure.val is Some(error) {
    raise error
  }
  result.val
}
