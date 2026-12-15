///|
priv enum XmlJob {
  Enter(TreeNode, Int32)
  Close(String)
}

///|
async fn render_xml(
  roots : Array[TreeNode],
  options : TreeOptions,
  counts : TreeCounts,
  output : TreeOutput,
) -> Unit {
  let nl = if options.no_indent { "" } else { "\n" }
  let pad = if options.no_indent { "" } else { "  " }
  let encoding = match options.charset {
    Some(name) => " encoding=\"" + html_escape(name) + "\""
    None => ""
  }
  output.write("<?xml version=\"1.0\"" + encoding + "?>" + nl + "<tree>" + nl)
  let pending : Array[XmlJob] = []
  for root in roots {
    pending.push(Enter(root, 0))
    while pending.pop() is Some(job) {
      match job {
        Close(text) => output.write(text)
        Enter(node, depth) => {
          let root = depth == 0
          let indent = pad.repeat(depth + 1)
          let tag = kind_name(node.kind)
          let name = html_escape(node_label(node, options, root))
          output.write(indent + "<" + tag + " name=\"" + name + "\"")
          if node.info is Some(lines) {
            output.write(" info=\"" + html_escape(lines.join("\n")) + "\"")
          }
          if node.detail is Target(target) {
            output.write(" target=\"" + html_escape(target) + "\"")
          }
          if node.numbers.inode is Some(inode) {
            output.write(" inode=\"\{inode}\"")
          }
          if node.numbers.device is Some(device) {
            output.write(" dev=\"\{device.to_int()}\"")
          }
          if options.show_size && node.size is Some(size) {
            output.write(" size=\"" + size.to_string() + "\"")
          }
          if node.date_text(options) is Some(date) {
            output.write(" time=\"" + html_escape(date) + "\"")
          }
          output.write(">")
          if node_note(node, options, root) is Some(note) {
            output.write("<error>" + html_escape(note) + "</error>")
          }
          let close = "</" + tag + ">" + nl
          if root || !node.children.is_empty() || node.detail is ListedContents {
            // Even compact XML starts the contents of a directory on a new line.
            output.write("\n")
            pending.push(Close(indent + close))
            for i = node.children.length() - 1; i >= 0; i = i - 1 {
              pending.push(Enter(node.children[i], depth + 1))
            }
          } else {
            output.write(close)
          }
        }
      }
    }
  }
  if !options.no_report {
    output.write(pad + "<report>" + nl)
    if options.disk_usage {
      output.write(pad + pad + "<size>\{counts.size}</size>" + nl)
    }
    output.write(
      pad + pad + "<directories>\{counts.directories}</directories>" + nl,
    )
    if !options.directories_only {
      output.write(pad + pad + "<files>\{counts.files}</files>" + nl)
    }
    output.write(pad + "</report>" + nl)
  }
  output.write("</tree>\n")
}
