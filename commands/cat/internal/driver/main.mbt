///|
priv enum Numbering {
  Off
  All
  Nonblank
}

///|
priv enum LineState {
  Start
  AfterBlank
  Content
  PendingCR
}

///|
priv struct Renderer {
  numbering : Numbering
  squeeze : Bool
  ends : Bool
  nonprinting : Bool
  tabs : Bool
  mut state : LineState
  mut number : Int64
}

///|
fn Renderer::new(options : @args.ParsedArgs) -> Renderer? {
  let numbering = if options.contains("number-nonblank") {
    Nonblank
  } else if options.contains("number") {
    All
  } else {
    Off
  }
  let squeeze = options.contains("squeeze-blank")
  let all = options.contains("show-all")
  let show_e = options.contains("show-ends-nonprinting")
  let show_t = options.contains("show-tabs-nonprinting")
  let ends = all || show_e || options.contains("show-ends")
  let tabs = all || show_t || options.contains("show-tabs")
  let nonprinting = all ||
    show_e ||
    show_t ||
    options.contains("show-nonprinting")
  if numbering is Off && !squeeze && !ends && !tabs && !nonprinting {
    return None
  }
  Some({
    numbering,
    squeeze,
    ends,
    tabs,
    nonprinting,
    state: Start,
    number: 1L,
  })
}

///|
fn visible(out : @buffer.Buffer, byte : Byte) -> Unit {
  let code = byte.to_int()
  if code >= 128 {
    out.write_bytesview(b"M-")
  }
  let low = code & 127
  if low < 32 {
    out.write_byte(b'^')
    out.write_byte((low + 64).to_byte())
  } else if low == 127 {
    out.write_bytesview(b"^?")
  } else {
    out.write_byte(low.to_byte())
  }
}

///|
/// Only -E needs one byte of lookahead, even across file boundaries.
fn Renderer::render(self : Renderer, input : BytesView) -> Bytes {
  let out = @buffer.Buffer(capacity=input.length())
  for byte in input {
    match self.state {
      PendingCR =>
        if byte == b'\n' {
          out.write_bytesview(b"^M")
        } else {
          out.write_byte(b'\r')
        }
      Start | AfterBlank => {
        let blank = byte == b'\n'
        if blank && self.squeeze && self.state is AfterBlank {
          continue
        }
        if self.numbering is All || (self.numbering is Nonblank && !blank) {
          let digits = self.number.to_string()
          for _ in 0..<(6 - digits.length()) {
            out.write_byte(b' ')
          }
          out.write_string_utf8(digits)
          out.write_byte(b'\t')
          self.number += 1
        }
      }
      Content => ()
    }
    if byte == b'\n' {
      if self.ends {
        out.write_byte(b'$')
      }
      out.write_byte(byte)
      self.state = if self.state is (Start | AfterBlank) {
        AfterBlank
      } else {
        Start
      }
    } else if byte == b'\r' && self.ends && !self.nonprinting {
      self.state = PendingCR
    } else {
      self.state = Content
      if byte == b'\t' {
        if self.tabs {
          out.write_bytesview(b"^I")
        } else {
          out.write_byte(byte)
        }
      } else if self.nonprinting {
        visible(out, byte)
      } else {
        out.write_byte(byte)
      }
    }
  }
  out.to_bytes()
}

///|
async fn copy(
  reader : &@io.BinaryReader,
  buffer : FixedArray[Byte],
  renderer : Renderer?,
) -> Unit {
  let bytes = buffer.unsafe_reinterpret_as_bytes()
  while reader.read_into(buffer.mut_view()) is count && count > 0 {
    match renderer {
      None => @stdio.stdout.write(bytes[:count])
      Some(format) => @stdio.stdout.write(format.render(bytes[:count]))
    }
  }
}

///|
pub async fn run_main() -> Unit {
  let args = @env.args()[1:]
  if args is ["--version"] {
    @stdio.stdout.text.write("cat \{MODULE_VERSION}\n")
    return
  }
  let parsed = @args.parse(args, option_specs()) catch {
    CliError(option~, message~, ..) => {
      @stdio.stderr.text.write("cat: \{message}: '\{option}'\n")
      @env.exit(1)
      return
    }
  }
  if parsed.contains("help") {
    @stdio.stdout.text.write(metadata_help())
    return
  }
  let operands = parsed.operands
  let sources = if operands.is_empty() { ["-"][:] } else { operands }
  let renderer = Renderer::new(parsed)
  let buffer = FixedArray::make(@stream.chunk_size, b'\x00')
  let mut failed = false
  for path in sources {
    try {
      if path == "-" {
        copy(@stdio.stdin, buffer, renderer)
      } else {
        let file = @fs.open(path, mode=ReadOnly)
        defer file.close()
        copy(file, buffer, renderer)
      }
    } catch {
      err => {
        @stdio.stderr.text.write("cat: \{@stream.transport_cause(err)}\n")
        failed = true
      }
    }
  }
  if renderer is Some({ state: PendingCR, .. }) {
    @stdio.stdout.write(b"\r")
  }
  if failed {
    @env.exit(1)
  }
}
