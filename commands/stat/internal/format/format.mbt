///|
pub enum Field {
  Literal(String)
  ByteValue(Byte)
  Warning(String)
  Value(Directive, Int32, Padding)
}

///|
#derive(Eq)
pub enum Padding {
  Left
  Right
  Zero
}

///|
pub enum Directive {
  BlockSize
  Name
  Kind
  Size
  Timestamp(@fsops.TimestampKind, Bool)
  Inode
  FilesystemDevice(DeviceFormat)
  DeviceNumber
}

///|
pub enum DeviceFormat {
  Decimal
  Hex
  Major
  Minor
}

///|
const MAX_WIDTH = 100000000

///|
pub fn parse(format : String, escapes~ : Bool = false) -> Array[Field] raise {
  let fields = []
  let mut start = 0
  let mut index = 0
  while index < format.length() {
    if escapes && format[index] == '\\' {
      if index > start {
        fields.push(Literal(format[start:index].to_owned()))
      }
      index = parse_escape(format, index + 1, fields)
      start = index
      continue
    }
    if format[index] != '%' {
      index += 1
      continue
    }
    if index > start {
      fields.push(Literal(format[start:index].to_owned()))
    }
    index += 1
    if index == format.length() {
      fields.push(Literal("%"))
      return fields
    }
    if format[index] == '%' {
      fields.push(Literal("%"))
      index += 1
      start = index
      continue
    }
    let mut padding = Right
    while index < format.length() && format[index] is ('-' | '0') {
      if format[index] == '-' {
        padding = Left
      } else if padding != Left {
        padding = Zero
      }
      index += 1
    }
    let mut width = 0
    while index < format.length() && format[index] is ('0'..<='9') {
      let digit = format[index].to_int() - 48
      guard width <= (MAX_WIDTH - digit) / 10 else {
        raise Failure("format width out of range")
      }
      width = width * 10 + digit
      index += 1
    }
    guard index < format.length() else {
      raise Failure("incomplete format directive")
    }
    let directive : Directive = match format[index] {
      'n' => Name
      'F' => Kind
      's' => Size
      'X' | 'x' => Timestamp(AccessTime, format[index] == 'x')
      'Y' | 'y' => Timestamp(ModificationTime, format[index] == 'y')
      'Z' | 'z' => Timestamp(StatusChangeTime, format[index] == 'z')
      'B' => BlockSize
      'i' => Inode
      'd' => FilesystemDevice(Decimal)
      'D' => FilesystemDevice(Hex)
      'H' | 'L' if index + 1 < format.length() && format[index + 1] == 'd' => {
        let major = format[index] == 'H'
        index += 1
        FilesystemDevice(if major { Major } else { Minor })
      }
      'r' | 'R' | 't' | 'T' => DeviceNumber
      'H' | 'L' if index + 1 < format.length() && format[index + 1] == 'r' => {
        index += 1
        DeviceNumber
      }
      _ =>
        raise Failure(
          "unsupported format directive: %" + format[index:index + 1].to_owned(),
        )
    }
    if padding == Zero && directive is (Name | Kind | Timestamp(_, true)) {
      padding = Right
    }
    fields.push(Value(directive, width, padding))
    index += 1
    start = index
  }
  if start < format.length() {
    fields.push(Literal(format[start:].to_owned()))
  }
  fields
}

///|
pub async fn render(
  fields : ArrayView[Field],
  path : String,
  mounts~ : @mountinfo.Table,
  follow~ : Bool,
  warn~ : async (String) -> Unit,
) -> Bytes {
  let kind = @fs.kind(path, follow_symlink=follow)
  let output = @buffer.Buffer()
  let mut numbers : @mountinfo.Numbers? = None
  let mut size = None
  let stamps : Array[(@fsops.TimestampKind, @fsops.FileTimestamp)] = []
  let mut zone : @time_zone.Zone? = None
  for item in fields {
    let (field, width, padding) = match item {
      Literal(text) => {
        output.write_string_utf8(text)
        continue
      }
      ByteValue(byte) => {
        output.write_byte(byte)
        continue
      }
      Warning(message) => {
        warn(message)
        continue
      }
      Value(field, width, padding) => (field, width, padding)
    }
    if (field is Size || (field is Kind && kind is Regular)) && size is None {
      let entry = if follow { @fs.realpath(path) } else { path }
      size = Some(
        @fs.file_size(entry) catch {
          @os_error.OsError(OperationNotSupported, ..) =>
            raise Failure("entry size is unavailable")
          error => raise error
        },
      )
    }
    let text = match field {
      Name => path
      Size => size.unwrap().to_string()
      BlockSize => "512"
      Kind =>
        match kind {
          Regular =>
            if size == Some(0L) {
              "regular empty file"
            } else {
              "regular file"
            }
          Directory => "directory"
          SymLink => "symbolic link"
          Socket => "socket"
          Pipe => "fifo"
          BlockDevice => "block special file"
          CharDevice | Console => "character special file"
          _ => "unknown"
        }
      Timestamp(field, formatted) => {
        let stamp = match stamps.iter().find_first(pair => pair.0 == field) {
          Some((_, value)) => value
          None => {
            let value = @fsops.read_file_timestamp(
              path,
              field,
              follow_symlink=follow,
            )
            stamps.push((field, value))
            value
          }
        }
        if formatted {
          if zone is None {
            zone = Some(@time_zone.load())
          }
          let instant = zone
            .unwrap()
            .at_unix(stamp.seconds, nanosecond=stamp.nanoseconds)
          @time_zone.format(instant, "%F %T.%N %z")
        } else {
          stamp.seconds.to_string()
        }
      }
      Inode | FilesystemDevice(_) => {
        guard @async.platform is Linux else {
          raise Failure("filesystem numbers require Linux procfs")
        }
        let entry = match numbers {
          Some(entry) => entry
          None => {
            let entry = @mountinfo.file_numbers(path, kind) catch {
              _ => raise Failure("cannot read Linux fdinfo")
            }
            numbers = Some(entry)
            entry
          }
        }
        if field is FilesystemDevice(format) {
          let mount = mounts.lookup(entry.mount_id) catch {
            _ => raise Failure("cannot read Linux mount information")
          }
          match format {
            Decimal => mount.device().to_string()
            Hex => mount.device().to_string(radix=16)
            Major => mount.major.to_string()
            Minor => mount.minor.to_string()
          }
        } else {
          guard entry.inode is Some(inode) else {
            raise Failure("inode unavailable for this file type")
          }
          inode.to_string()
        }
      }
      DeviceNumber => {
        if kind is (BlockDevice | CharDevice | Console) {
          raise Failure("special-file device number is unavailable")
        }
        "0"
      }
    }
    if width <= text.length() {
      output.write_string_utf8(text)
      continue
    }
    let bytes = @utf8.encode(text)
    let count = width - bytes.length()
    match padding {
      Left => {
        output.write_bytesview(bytes)
        for _ in 0..<count {
          output.write_byte(b' ')
        }
      }
      Right | Zero => {
        let sign = padding == Zero && text.has_prefix("-")
        if sign {
          output.write_byte(b'-')
        }
        let fill = if padding == Zero { b'0' } else { b' ' }
        for _ in 0..<count {
          output.write_byte(fill)
        }
        output.write_bytesview(if sign { bytes[1:] } else { bytes[:] })
      }
    }
  }
  output.to_bytes()
}
