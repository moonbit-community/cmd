///|
fn json_string(value : String) -> String {
  @json.to_json(value).stringify()
}

///|
fn kind_name(kind : @fs.FileKind) -> String {
  match kind {
    Directory => "directory"
    Regular => "file"
    SymLink => "link"
    Pipe => "fifo"
    Socket => "socket"
    BlockDevice => "block"
    CharDevice => "char"
    _ => "unknown"
  }
}

///|
priv enum JsonJob {
  Node(TreeNode, Int32)
  Text(String)
  End(Int32)
}

///|
async fn render_json(
  roots : Array[TreeNode],
  options : TreeOptions,
  counts : TreeCounts,
  output : TreeOutput,
) -> Unit {
  let nl = if options.no_indent { "" } else { "\n" }
  let pad = if options.no_indent { "" } else { "  " }
  output.write("[" + nl)
  let pending : Array[JsonJob] = []
  for index = roots.length() - 1; index >= 0; index = index - 1 {
    pending.push(Text(if index + 1 < roots.length() { "," + nl } else { nl }))
    pending.push(Node(roots[index], 0))
  }
  while pending.pop() is Some(job) {
    match job {
      Text(text) => output.write(text)
      End(depth) => output.write(pad.repeat(depth + 1) + "]}")
      Node(node, depth) => {
        let root = depth == 0
        let indent = pad.repeat(depth + 1)
        let out = StringBuilder()
        out.write_string(
          indent +
          "{\"type\":" +
          json_string(kind_name(node.kind)) +
          ",\"name\":" +
          json_string(node_label(node, options, root)),
        )
        if node.info is Some(lines) {
          out.write_string(",\"info\":" + json_string(lines.join("\n")))
        }
        if node.detail is Target(target) {
          out.write_string(",\"target\":" + json_string(target))
        }
        if node.numbers.inode is Some(inode) {
          out.write_string(",\"inode\":\{inode}")
        }
        if node.numbers.device is Some(device) {
          out.write_string(",\"dev\":\{device.to_int()}")
        }
        if options.show_size && node.size is Some(size) {
          out.write_string(
            ",\"size\":" +
            (if options.size_style is (HumanSize | SiSize) {
              json_string(size_text(size, options.size_style).trim().to_owned())
            } else {
              size.to_string()
            }),
          )
        }
        if node.date_text(options) is Some(date) {
          out.write_string(",\"time\":" + json_string(date))
        }
        if !node.children.is_empty() || node.detail is ListedContents {
          out.write_string(",\"contents\":[" + nl)
          pending.push(End(depth))
          for index = node.children.length() - 1; index >= 0; index = index - 1 {
            pending.push(
              Text(
                if index + 1 < node.children.length() {
                  "," + nl
                } else {
                  nl
                },
              ),
            )
            pending.push(Node(node.children[index], depth + 1))
          }
        } else if node_note(node, options, root) is Some(note) {
          out.write_string(
            ",\"contents\":[{\"error\": " +
            json_string(note) +
            "}" +
            (if root { nl + indent } else { pad }) +
            "]}",
          )
        } else {
          out.write_char('}')
        }
        output.write(out.to_string())
      }
    }
  }
  let out = StringBuilder()
  if !options.no_report {
    out.write_string("," + nl + pad + "{\"type\":\"report\"")
    if options.disk_usage {
      out.write_string(",\"size\":" + counts.size.to_string())
    }
    out.write_string(",\"directories\":" + counts.directories.to_string())
    if !options.directories_only {
      out.write_string(",\"files\":" + counts.files.to_string())
    }
    out.write_char('}')
  }
  out.write_string(nl + "]\n")
  output.write(out.to_string())
}

///|
fn html_escape(value : String) -> String {
  let out = StringBuilder()
  for c in value {
    out.write_string(
      match c {
        '&' => "&amp;"
        '<' => "&lt;"
        '>' => "&gt;"
        '"' => "&quot;"
        _ => c.to_string()
      },
    )
  }
  out.to_string()
}

///|
fn url_path(value : String, terminal~ : Bool = false) -> String {
  let out = StringBuilder()
  let hex = b"0123456789ABCDEF"
  for byte in @utf8.encode(value) {
    let verbatim = if terminal {
      byte is (b' '..<=b'~') &&
      !(byte
      is (b'!'
      | b'#'
      | b'$'
      | b'&'
      | b'\''
      | b'('
      | b')'
      | b'*'
      | b'+'
      | b','
      | b':'
      | b';'
      | b'='
      | b'?'
      | b'@'
      | b'['
      | b']'))
    } else {
      byte
      is (b'A'..<=b'Z'
      | b'a'..<=b'z'
      | b'0'..<=b'9'
      | b'-'
      | b'.'
      | b'_'
      | b'~'
      | b'/')
    }
    if verbatim {
      out.write_char(byte.to_int().unsafe_to_char())
    } else {
      out.write_char('%')
      out.write_char(hex[byte.to_int() / 16].to_int().unsafe_to_char())
      out.write_char(hex[byte.to_int() % 16].to_int().unsafe_to_char())
    }
  }
  out.to_string()
}

///|
fn html_intro(title : String, charset : String) -> String {
  "<!DOCTYPE html>\n<html>\n<head>\n <meta http-equiv=\"Content-Type\" content=\"text/html; charset=" +
  html_escape(charset) +
  "\">\n <meta name=\"Author\" content=\"Made by 'tree'\">\n <meta name=\"GENERATOR\" content=\"cli/tree " +
  MODULE_VERSION +
  "\">\n <title>" +
  html_escape(title) +
  "</title>\n" +
  " <style>body{font-family:monospace,sans-serif;color:black}p{margin:0;white-space:pre-wrap}a{text-decoration:none}a:hover{text-decoration:underline;background:yellow}.VERSION{font:small sans-serif}.NORM{color:black}.FIFO{color:purple}.CHAR,.BLOCK{color:yellow}.DIR{color:blue}.LINK{color:aqua}.SOCK{color:fuchsia}.EXEC{color:green}</style>\n</head>\n<body>\n\t<h1>" +
  html_escape(title) +
  "</h1><p>\n"
}

///|
fn html_node_line(
  node : TreeNode,
  options : TreeOptions,
  base : String,
  root_path : String,
  root : Bool,
) -> String {
  let out = StringBuilder()
  out.write_string("<a")
  if options.html_colors {
    let class_name = match node.kind {
      Directory => "DIR"
      SymLink => "LINK"
      Pipe => "FIFO"
      Socket => "SOCK"
      BlockDevice => "BLOCK"
      CharDevice => "CHAR"
      _ => "NORM"
    }
    out.write_string(" class=\"" + class_name + "\"")
  }
  if node.info is Some(lines) {
    out.write_string(" title=\"" + html_escape(lines.join("\n")) + "\"")
  }
  if !options.no_links {
    let offset = base.has_prefix("-")
    let host = if offset { base[1:].to_owned() } else { base }
    let path = if offset && node.path.has_prefix(root_path) {
      node.path[root_path.length():].to_owned()
    } else {
      node.path
    }
    let href = host +
      url_path(path) +
      (if node.kind == Directory { "/" } else { "" })
    out.write_string(" href=\"" + html_escape(href) + "\"")
  }
  out.write_string(">" + html_escape(node_label(node, options, root)) + "</a>")
  if node_note(node, options, root) is Some(note) {
    out.write_string("  [" + html_escape(note) + "]")
  }
  out.write_string("<br>\n")
  out.to_string()
}

///|
async fn copy_template(path : String, output : TreeOutput) -> Unit {
  // tree treats a header or footer it cannot open as an empty fragment.
  let file = @fs.open(path, mode=ReadOnly) catch { _ => return }
  defer file.close()
  // Bound regular-file reads even if the fragment aliases the output.
  let mut remaining = match file.kind() {
    Directory => return
    Regular => file.size()
    _ => @int64.MAX_VALUE
  }
  output.flush()
  let chunks = @stream.ChunkReader::new(file)
  while remaining > 0 {
    guard chunks.read(
        max_len=remaining.min(@stream.chunk_size.to_int64()).to_int(),
      )
      is Some(bytes) else {
      break
    }
    (output.send)(bytes)
    remaining -= bytes.length().to_int64()
  }
}

///|
async fn render_html(
  roots : Array[TreeNode],
  options : TreeOptions,
  counts : TreeCounts,
  output : TreeOutput,
) -> Unit {
  if options.html_intro is Some(path) {
    copy_template(path, output)
  } else {
    output.write(html_intro(options.title, options.charset.unwrap_or("UTF-8")))
  }
  for root in roots {
    render_lines(root, options, output)
  }
  let out = StringBuilder()
  if !options.no_report {
    out.write_string("<br><br><p>\n\n")
    write_report(counts, out, options)
    out.write_string("\n</p>\n")
  }
  if options.html_outro is Some(path) {
    output.write(out.to_string())
    copy_template(path, output)
    return
  }
  out.write_string(
    "\t<hr>\n\t<p class=\"VERSION\">cli/tree " +
    MODULE_VERSION +
    "</p>\n</body>\n</html>\n",
  )
  output.write(out.to_string())
}
