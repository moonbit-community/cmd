///|
priv struct Preservation {
  metadata : Set[String]
  mut source_mode : Bool
  mut require_context : Bool
  mut require_xattr : Bool
}

///|
fn Preservation::apply(
  self : Preservation,
  list : String,
  preserve~ : Bool,
) -> Unit raise @args.CliError {
  let option = if preserve { "--preserve" } else { "--no-preserve" }
  for word in list.split(",") {
    let name = @args.gnu_choice(option, word.to_owned(), [
      ["mode"],
      ["timestamps"],
      ["ownership"],
      ["links"],
      ["context"],
      ["xattr"],
      ["all"],
    ])
    match name {
      "mode" => self.source_mode = preserve
      "context" => self.require_context = preserve
      "xattr" => self.require_xattr = preserve
      "all" => {
        self.source_mode = preserve
        if preserve {
          for field in ["timestamps", "ownership", "links"] {
            self.metadata.insert(field)
          }
        } else {
          self.metadata.clear()
        }
      }
      _ =>
        if preserve {
          self.metadata.insert(name)
        } else {
          self.metadata.remove(name)
        }
    }
  }
}
