///|
let reference_license =
  #|gzip 1.14
  #|Copyright (C) 2025 Free Software Foundation, Inc.
  #|Copyright (C) 1993 Jean-loup Gailly.
  #|This is free software.  You may redistribute copies of it under the terms of
  #|the GNU General Public License <https://www.gnu.org/licenses/gpl.html>.
  #|There is NO WARRANTY, to the extent permitted by law.

///|
priv enum Verbosity {
  Quiet
  Normal
  Verbose
}

///|
fn stdout_action(kept : Bool) -> String {
  if kept {
    " -- created stdout\n"
  } else {
    " -- replaced with stdout\n"
  }
}

///|
async fn report_named_output(command : String, kept : Bool) -> Unit {
  let reason = if kept {
    "cannot preserve file metadata for named output"
  } else {
    "in-place replacement is unsupported"
  }
  @stdio.stderr.text.write("\{command}: \{reason}; use -c\n")
}

///|
fn ratio(sizes : @gzipops.Sizes) -> String {
  let percent = if sizes.uncompressed == 0L {
    0.0
  } else {
    let saved = sizes.uncompressed - (sizes.compressed - sizes.overhead)
    100.0 * saved.to_double() / sizes.uncompressed.to_double()
  }
  let bytes = FixedArray::make(8, b'\x00')
  bytes.unsafe_write_uint64_le(0, percent.reinterpret_as_uint64())
  let value = @numfmt.decode(bytes.unsafe_reinterpret_as_bytes(), Binary64)
  let sign = if value.is_negative() { "-" } else { "" }
  let digits = @numfmt.format_magnitude(value, 'f', Some(1), false, Binary64)
  (sign + digits).pad_start(5, ' ') + "%"
}

///|
fn columns(sizes : @gzipops.Sizes) -> String {
  sizes.compressed.to_string().pad_start(19, ' ') +
  " " +
  sizes.uncompressed.to_string().pad_start(19, ' ') +
  " " +
  ratio(sizes)
}

///|
priv struct Listing {
  verbosity : Verbosity
  zone : @time_zone.Zone?
  mut timestamp : Int64
  mut compressed : Int64
  mut uncompressed : Int64
  mut overhead : Int64
}

///|
async fn Listing::new(verbosity : Verbosity) -> Listing {
  let zone = if verbosity is Verbose {
    Some(@time_zone.load()) catch {
      _ => None
    }
  } else {
    None
  }
  {
    verbosity,
    zone,
    timestamp: 0L,
    compressed: 0L,
    uncompressed: 0L,
    overhead: 0L,
  }
}

///|
async fn Listing::row(
  self : Listing,
  report : @gzipops.DecodeReport,
  name : Bytes,
) -> Unit {
  let verbose = self.verbosity is Verbose
  if self.compressed == 0L && !(self.verbosity is Quiet) {
    if verbose {
      @stdio.stdout.text.write("method  crc     date  time  ")
    }
    @stdio.stdout.text.write(
      "         compressed        uncompressed  ratio uncompressed_name\n",
    )
  }
  if verbose {
    let date = if self.zone is Some(zone) {
      @time_zone.format(zone.at_unix(self.timestamp), "%b %e %H:%M") catch {
        _ => "??? ?? ??:??"
      }
    } else {
      "??? ?? ??:??"
    }
    let crc = report.crc.to_string(radix=16).pad_start(8, '0')
    @stdio.stdout.text.write("defla \{crc} \{date} ")
  }
  self.compressed += report.sizes.compressed
  self.uncompressed += report.sizes.uncompressed
  @stdio.stdout.text.write(
    columns({ ..report.sizes, overhead: self.overhead, }) + " ",
  )
  @stdio.stdout.write(name)
  @stdio.stdout.write(b"\n")
}

///|
async fn Listing::totals(self : Listing) -> Unit {
  guard self.compressed > 0L && self.uncompressed > 0L else { return }
  let sizes : @gzipops.Sizes = {
    compressed: self.compressed,
    uncompressed: self.uncompressed,
    overhead: self.overhead,
  }
  let line = match self.verbosity {
    Verbose => " ".repeat(28) + columns(sizes)
    Normal => columns(sizes)
    Quiet => ratio(sizes)
  }
  @stdio.stdout.text.write(line + " (totals)\n")
}

///|
fn list_name(path : String, ending : String?) -> Bytes {
  guard ending is Some(suffix) else { return @utf8.encode(path) }
  let stem = path[:path.length() - suffix.length()]
  if suffix[:].equal_ignore_ascii_case(".tgz") ||
    suffix[:].equal_ignore_ascii_case(".taz") {
    @utf8.encode(stem.to_owned() + ".tar")
  } else {
    @utf8.encode(stem)
  }
}

///|
// GNU last_component skips leading separators and keeps trailing separators
// with the last nonempty component of a stored name.
fn basename_start(name : Bytes, windows : Bool) -> Int32 {
  fn separator(byte : Byte) -> Bool {
    byte == b'/' || (windows && byte == b'\\')
  }
  let mut start = 0
  let mut previous_separator = false
  for i, byte in name {
    if separator(byte) {
      if start == i {
        start += 1
      }
      previous_separator = true
    } else {
      if previous_separator {
        start = i
      }
      previous_separator = false
    }
  }
  start
}
