///|
priv enum StartingPoints {
  Paths(Iter[String])
  List(StartingList)
}

///|
priv struct StartingList {
  scanner : @stream.LineScanner
  label : String
  mut number : Int64
  mut failed : Bool
}

///|
fn StartingPoints::from_reader(
  reader : &@io.Reader,
  name : String,
) -> StartingPoints {
  List({
    scanner: @stream.LineScanner::new(reader, delimiter=b'\x00'),
    label: @quoting.locale_word(name),
    number: 0L,
    failed: false,
  })
}

///|
async fn StartingList::reject(self : StartingList, reason : String) -> Unit {
  self.failed = true
  @stdio.stderr.write("find: \{self.label}:\{self.number}: \{reason}\n")
}

///|
async fn StartingPoints::next(self : StartingPoints) -> String? {
  let list = match self {
    Paths(paths) => return paths.next()
    List(list) => list
  }
  for ;; {
    let record = list.scanner.next() catch {
      err => {
        list.failed = true
        @stdio.stderr.write(
          "find: \{list.label}: read error: \{find_error_message(err)}\n",
        )
        return None
      }
    }
    guard record is Some(record) else { return None }
    list.number += 1
    if record.data.is_empty() {
      list.reject("invalid zero-length file name")
      continue
    }
    let path = @utf8.decode(record.data, ignore_bom=false) catch {
      _ => {
        list.reject("starting point is not valid UTF-8")
        continue
      }
    }
    return Some(path)
  }
}
