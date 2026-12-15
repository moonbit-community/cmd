///|
pub(all) enum Field {
  Literal(String)
  ByteValue(Byte)
  Warning(String)
  Name
  Kind
  Size
  Timestamp(@fsops.TimestampKind, Bool)
  Inode
  FilesystemDevice(DeviceFormat)
  DeviceNumber
}

///|
pub(all) enum DeviceFormat {
  Decimal
  Hex
  Major
  Minor
}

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
    fields.push(
      match format[index] {
        '%' => Literal("%")
        'n' => Name
        'F' => Kind
        's' => Size
        'X' | 'x' => Timestamp(AccessTime, format[index] == 'x')
        'Y' | 'y' => Timestamp(ModificationTime, format[index] == 'y')
        'Z' | 'z' => Timestamp(StatusChangeTime, format[index] == 'z')
        'B' => Literal("512")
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
            "unsupported format directive: %" +
            format[index:index + 1].to_owned(),
          )
      },
    )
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
  let mut zone : @time_zone.Zone? = None
  for field in fields {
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
    match field {
      Name => output.write_string_utf8(path)
      Literal(text) => output.write_string_utf8(text)
      ByteValue(byte) => output.write_byte(byte)
      Warning(message) => warn(message)
      Size => output.write_string_utf8(size.unwrap().to_string())
      Kind =>
        output.write_string_utf8(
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
          },
        )
      Timestamp(field, formatted) => {
        let stamp = @fsops.read_file_timestamp(
          path,
          field,
          follow_symlink=follow,
        )
        if formatted {
          if zone is None {
            zone = Some(@time_zone.load())
          }
          let instant = zone
            .unwrap()
            .at_unix(stamp.seconds, nanosecond=stamp.nanoseconds)
          output.write_string_utf8(@time_zone.format(instant, "%F %T.%N %z"))
        } else {
          output.write_string_utf8(stamp.seconds.to_string())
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
          output.write_string_utf8(
            match format {
              Decimal => mount.device().to_string()
              Hex => mount.device().to_string(radix=16)
              Major => mount.major.to_string()
              Minor => mount.minor.to_string()
            },
          )
        } else {
          guard entry.inode is Some(inode) else {
            raise Failure("inode unavailable for this file type")
          }
          output.write_string_utf8(inode.to_string())
        }
      }
      DeviceNumber => {
        if kind is (BlockDevice | CharDevice | Console) {
          raise Failure("special-file device number is unavailable")
        }
        output.write_byte(b'0')
      }
    }
  }
  output.to_bytes()
}
