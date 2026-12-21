///|
// These are terminal bytes. Converting a legacy branch through String would
// turn its line drawing characters into a different byte sequence.
priv struct Guides {
  vertical : Bytes
  branch : Bytes
  corner : Bytes
}

///|
let ascii_guides : Guides = {
  vertical: b"|   ",
  branch: b"|-- ",
  corner: b"\x60-- ",
}

///|
let charsets : Array[(Array[String], Guides)] = [
  (
    [
      "ISO-8859-1", "ISO-8859-1:1987", "ISO_8859-1", "latin1", "l1", "IBM819", "CP819",
      "csISOLatin1", "ISO-8859-3", "ISO_8859-3:1988", "ISO_8859-3", "latin3", "ls",
      "csISOLatin3", "ISO-8859-7", "ISO_8859-7:1987", "ISO_8859-7", "ELOT_928", "ECMA-118",
      "greek", "greek8", "csISOLatinGreek", "ISO-8859-8", "ISO_8859-8:1988", "iso-ir-138",
      "ISO_8859-8", "hebrew", "csISOLatinHebrew", "ISO-8859-9", "ISO_8859-9:1989",
      "iso-ir-148", "ISO_8859-9", "latin5", "l5", "csISOLatin5",
    ],
    { ..ascii_guides, corner: b"&middot;-- ", },
  ),
  (
    ["Shift_JIS", "MS_Kanji", "csShiftJIS"],
    { vertical: b"\x84\xa0  ", branch: b"\x84\xa5 ", corner: b"\x84\xa4 ", },
  ),
  (
    [
      "EUC-JP", "Extended_UNIX_Code_Packed_Format_for_Japanese", "csEUCPkdFmtJapanese",
    ],
    { vertical: b"\xa8\xa2  ", branch: b"\xa8\xa7 ", corner: b"\xa8\xa6 ", },
  ),
  (
    ["EUC-KR", "csEUCKR"],
    { vertical: b"\xa6\xa2  ", branch: b"\xa6\xa7 ", corner: b"\xa6\xa6 ", },
  ),
  (
    ["ISO-2022-JP", "csISO2022JP", "ISO-2022-JP-2", "csISO2022JP2"],
    {
      vertical: b"\x1b$B(\"\x1b(B  ",
      branch: b"\x1b$B('\x1b(B ",
      corner: b"\x1b$B(&\x1b(B ",
    },
  ),
  (
    [
      "IBM437", "cp437", "437", "csPC8CodePage437", "IBM852", "cp852", "852", "csPCp852",
      "IBM863", "cp863", "863", "csIBM863", "IBM855", "cp855", "855", "csIBM855",
      "IBM865", "cp865", "865", "csIBM865", "IBM866", "cp866", "866", "csIBM866",
      "IBM850", "cp850", "850", "csPC850Multilingual", "IBM00858", "CCSID00858",
      "CP00858", "PC-Multilingual-850+euro", "IBM869", "cp869", "869", "cp-gr", "csIBM869",
    ],
    {
      vertical: b"\xb3   ",
      branch: b"\xc3\xc4\xc4 ",
      corner: b"\xc0\xc4\xc4 ",
    },
  ),
  (
    ["GB2312", "csGB2312"],
    { vertical: b"\xa9\xa6  ", branch: b"\xa9\xc0 ", corner: b"\xa9\xb8 ", },
  ),
  (
    ["UTF-8", "utf8"],
    {
      vertical: @utf8.encode("│\u00a0\u00a0 "),
      branch: @utf8.encode("├── "),
      corner: @utf8.encode("└── "),
    },
  ),
  (
    ["Big5", "csBig5"],
    { vertical: b"\xa2x  ", branch: b"\xa2u ", corner: b"\xa2| ", },
  ),
  (["VISCII", "csVISCII"], ascii_guides),
  (
    ["KOI8-R", "csKOI8R", "KOI8-U"],
    {
      vertical: b"\x81   ",
      branch: b"\x86\x80\x80 ",
      corner: b"\x84\x80\x80 ",
    },
  ),
  (
    [
      "ISO-8859-1-Windows-3.1-Latin-1", "csWindows31Latin1", "ISO-8859-2-Windows-Latin-2",
      "csWindows31Latin2", "windows-1250", "windows-1251", "windows-1253", "windows-1254",
      "windows-1255", "windows-1256", "windows-1256", "windows-1257",
    ],
    ascii_guides,
  ),
]

///|
fn charset_help() -> String {
  let list = StringBuilder()
  list.write_string("Valid charsets include:")
  for (names, _) in charsets {
    for name in names {
      list.write_string("\n  " + name)
    }
  }
  list.to_string()
}

///|
fn line_guides(options : TreeOptions) -> Guides {
  if options.ansi_lines {
    return { vertical: b"x   ", branch: b"tqq ", corner: b"mqq ", }
  }
  if options.charset is Some(charset) {
    let key = charset.to_lower()
    for (names, guides) in charsets {
      if names.any(name => name.to_lower() == key) {
        return guides
      }
    }
  }
  ascii_guides
}

///|
fn write_guides(
  out : @buffer.Buffer,
  guides : Guides,
  options : TreeOptions,
  last_at : Array[Bool],
  depth : Int32,
  annotation~ : Bool = false,
) -> Unit {
  if options.no_indent && !annotation {
    return
  }
  let html = options.format is Html(_)
  if options.ansi_lines {
    if depth > 0 {
      out.write_string_utf8("\u001b(0")
    }
  } else if html {
    out.write_byte(b'\t')
  }
  if depth == 0 {
    return
  }
  for level in 1..<(if annotation { depth + 1 } else { depth }) {
    if last_at[level] {
      out.write_string_utf8(
        if html && !options.ansi_lines {
          "&nbsp;&nbsp;&nbsp; "
        } else {
          "    "
        },
      )
    } else {
      out.write_bytesview(guides.vertical[:])
    }
  }
  if !annotation {
    let end = if last_at[depth] { guides.corner } else { guides.branch }
    out.write_bytesview(end[:])
  }
  if options.ansi_lines {
    out.write_string_utf8("\u001b(B")
  }
}

///|
fn annotation_marker(utf8 : Bool, index : Int32, count : Int32) -> String {
  if !utf8 {
    " [ "
  } else if count == 1 {
    " { "
  } else if index == 0 {
    " ⎧ "
  } else if index + 1 == count {
    " ⎩ "
  } else if index == 1 {
    " ⎨ "
  } else {
    " ⎪ "
  }
}

///|
async fn render_lines(
  root : TreeNode,
  options : TreeOptions,
  output : TreeOutput,
  to_file~ : Bool = false,
) -> Unit {
  let guides = line_guides(options)
  let prefix = match options.hyperlink {
    Some(link) if !(root.detail is Missing) => Some(link.prefix(root.path))
    _ => None
  }
  // Depth-first order keeps the last-sibling decision for each ancestor live
  // until every line of its subtree has been emitted.
  let last_at : Array[Bool] = []
  let pending = [(root, 0, true)]
  while pending.pop() is Some((node, depth, last)) {
    if depth == last_at.length() {
      last_at.push(last)
    } else {
      last_at[depth] = last
    }
    if !options.metadata_first {
      write_guides(output.pending, guides, options, last_at, depth)
    }
    let mut metadata_width = 0
    let date = node.date_text(options)
    if node.numbers.inode is Some(_) ||
      node.numbers.device is Some(_) ||
      (options.show_size && node.size is Some(_)) ||
      date is Some(_) {
      let fields = []
      if node.numbers.inode is Some(inode) {
        fields.push(left_pad(inode.to_string(), 7))
      }
      if node.numbers.device is Some(device) {
        fields.push(left_pad(device.to_int().to_string(), 3))
      }
      if options.show_size && node.size is Some(value) {
        fields.push(size_text(value, options.size_style)[1:].to_owned())
      }
      if date is Some(text) {
        fields.push(text)
      }
      let text = "[" + fields.join(" ") + "]  "
      if options.metadata_first && node.info is Some(_) {
        metadata_width = @utf8.encode(text).length()
      }
      output.pending.write_string_utf8(
        if options.format is Html(_) {
          (text + "  ").replace_all(old=" ", new="&nbsp;")
        } else {
          text
        },
      )
    }
    if options.metadata_first {
      write_guides(output.pending, guides, options, last_at, depth)
    }
    if options.format is Html(base) {
      output.write(html_node_line(node, options, base, root.path, depth == 0))
    } else {
      let line = StringBuilder()
      let link = prefix.map(base => {
        let relative = node.path[root.path.length():].trim_start(chars="/")
        base + url_path(relative.to_owned(), terminal=true) + "\u001b\\"
      })
      write_text_label(node, options, depth == 0, link, line)
      line.write_char('\n')
      output.write(line.to_string())
      if node.info is Some(lines) {
        let utf8 = options.charset is Some(charset) &&
          charset.to_lower() is ("utf-8" | "utf8")
        for i, description in lines {
          if metadata_width > 0 {
            // tree 2.2.1 sends only this padding to stdout even under -o.
            let padding = " ".repeat(metadata_width)
            if to_file {
              @stdio.stdout.text.write(padding)
            } else {
              output.write(padding)
            }
          }
          write_guides(
            output.pending,
            guides,
            options,
            last_at,
            depth,
            annotation=true,
          )
          output.write(
            annotation_marker(utf8, i, lines.length()) + description + "\n",
          )
        }
      }
    }
    for index = node.children.length() - 1; index >= 0; index = index - 1 {
      pending.push(
        (node.children[index], depth + 1, index + 1 == node.children.length()),
      )
    }
  }
}
