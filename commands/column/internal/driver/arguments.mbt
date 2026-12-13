///|
priv enum Mode {
  Columns
  Rows
  Table
  JsonTable
}

///|
priv struct Settings {
  mut mode : Mode
  mut separator : String?
  mut output_separator : String
  mut width : Int32
  mut limit : Int32
  mut keep_empty : Bool
  mut table : @layout.TableOptions
  mut table_name : String?
  mut repeat_header : Bool
}

///|
priv enum Request {
  Render(Settings, Array[String])
  Help
  Version
  UpstreamVersion
  Invalid(String)
}

///|
fn column_number(raw : String, what : String) -> Int32 raise Failure {
  let diagnostic = "\{what}: '\{raw}'"
  let text = raw.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = text.has_prefix("-")
  let start = if negative || text.has_prefix("+") { 1 } else { 0 }
  let mut end = start
  while end < text.length() && text[end] >= '0' && text[end] <= '9' {
    end += 1
  }
  guard start < end else { raise Failure::Failure(diagnostic) }
  let value = @string.parse_uint64(text[start:end], radix=10) catch {
    _ => raise Failure::Failure(diagnostic + ": Numerical result out of range")
  }
  if negative && value != 0UL {
    raise Failure::Failure(diagnostic + ": Numerical result out of range")
  }
  guard end == text.length() else { raise Failure::Failure(diagnostic) }
  guard value <= 4294967295UL else {
    raise Failure::Failure(diagnostic + ": Numerical result out of range")
  }
  // A MoonBit row or field count cannot exceed Int::MAX_VALUE.
  value.min(2147483647UL).to_int()
}

///|
fn parse_request(
  args : ArrayView[String],
  default_width : Int32,
  profile~ : @textwidth.Profile,
  posix~ : Bool,
) -> Request {
  let settings : Settings = {
    mode: Columns,
    separator: None,
    output_separator: DEFAULT_OUTPUT_SEPARATOR,
    width: default_width,
    limit: 0,
    keep_empty: false,
    table: @layout.TableOptions::new(),
    table_name: None,
    repeat_header: false,
  }
  let mut tree_column : String? = None
  let mut tree_id : String? = None
  let mut tree_parent : String? = None
  let mut immediate : Request? = None
  let operands = @cli.scan_gnu_options(args, option_specs(), posix~, (
    name,
    value,
  ) => {
    match (name, value) {
      ("help", _) => immediate = Some(Help)
      ("version", _) => immediate = Some(Version)
      ("upstream-version", _) => immediate = Some(UpstreamVersion)
      ("table", _) if settings.mode is Rows =>
        immediate = Some(
          Invalid("mutually exclusive arguments: --table --fillrows"),
        )
      ("fillrows", _) if settings.mode is Table =>
        immediate = Some(
          Invalid("mutually exclusive arguments: --table --fillrows"),
        )
      ("json", _) if settings.mode is Rows =>
        immediate = Some(
          Invalid("mutually exclusive arguments: --json --fillrows"),
        )
      ("fillrows", _) if settings.mode is JsonTable =>
        immediate = Some(
          Invalid("mutually exclusive arguments: --json --fillrows"),
        )
      ("json", _) => settings.mode = JsonTable
      ("table", _) if !(settings.mode is JsonTable) => settings.mode = Table
      ("table-name", _) => settings.table_name = value
      ("fillrows", _) => settings.mode = Rows
      ("separator", Some(sep)) =>
        if profile == CBytes && sep.iter().any(c => c.to_int() >= 128) {
          immediate = Some(
            Invalid(
              "failed to use input separator: Invalid or incomplete multibyte or wide character",
            ),
          )
        } else {
          settings.separator = Some(sep)
        }
      ("output-separator", Some(sep)) => settings.output_separator = sep
      ("output-width", Some("unlimited")) => settings.width = 0
      ("output-width", Some(raw)) | ("table-columns-limit", Some(raw)) => {
        let limit = name == "table-columns-limit"
        let description = if limit {
          "invalid columns limit argument"
        } else {
          "invalid columns argument"
        }
        let number = column_number(raw, description) catch {
          Failure::Failure(message) => {
            immediate = Some(Invalid(message))
            return true
          }
        }
        match number {
          0 if limit =>
            immediate = Some(Invalid("columns limit must be greater than zero"))
          n if limit => settings.limit = n
          n => settings.width = n
        }
      }
      ("keep-empty-lines", _) => settings.keep_empty = true
      ("tree", _) => tree_column = value
      ("tree-id", _) => tree_id = value
      ("tree-parent", _) => tree_parent = value
      ("table-header-repeat", _) => settings.repeat_header = true
      ("table-column", _) if settings.table.definitions is Some(Names(_)) =>
        immediate = Some(
          Invalid(
            "mutually exclusive arguments: --table-column --table-columns",
          ),
        )
      ("table-columns", _) if settings.table.definitions is Some(Properties(_)) =>
        immediate = Some(
          Invalid(
            "mutually exclusive arguments: --table-column --table-columns",
          ),
        )
      ("table-column", Some(spec)) => {
        let column = @layout.ColumnProperty::parse(spec)
        if settings.table.definitions is Some(Properties(columns)) {
          columns.push(column)
        } else {
          settings.table = {
            ..settings.table,
            definitions: Some(Properties([column])),
          }
        }
      }
      ("table-columns", Some(list)) =>
        settings.table = {
          ..settings.table,
          definitions: Some(Names(@layout.column_list(list))),
        }
      ("table-noheadings", _) =>
        settings.table = { ..settings.table, noheadings: true, }
      ("table-hide", Some(list)) =>
        settings.table = {
          ..settings.table,
          hide: Some(@layout.ColumnSelection::parse(list)),
        }
      ("table-right", Some(list)) =>
        settings.table = {
          ..settings.table,
          right: Some(@layout.ColumnSelection::parse(list)),
        }
      ("table-truncate", Some(list)) =>
        settings.table = {
          ..settings.table,
          truncate: Some(@layout.ColumnSelection::parse(list)),
        }
      ("table-noextreme", Some(list)) =>
        settings.table = {
          ..settings.table,
          noextreme: Some(@layout.ColumnSelection::parse(list)),
        }
      ("table-wrap", Some(list)) =>
        settings.table = {
          ..settings.table,
          wrap: Some(@layout.ColumnSelection::parse(list)),
        }
      ("table-maxout", _) =>
        settings.table = { ..settings.table, maxout: true, }
      ("table-order", Some(list)) =>
        settings.table = {
          ..settings.table,
          order: Some(@layout.column_list(list)),
        }
      _ => ()
    }
    immediate is Some(_)
  }) catch {
    @cli.CliError(message~, ..) =>
      return Invalid(message + "\nTry 'column --help' for more information.")
  }
  if immediate is Some(request) {
    return request
  }
  if tree_column is Some(column) {
    guard tree_id is Some(id) && tree_parent is Some(parent) else {
      return Invalid(
        "options --tree-id and --tree-parent are required for tree formatting",
      )
    }
    settings.table = { ..settings.table, tree: Some({ column, id, parent, }), }
    if !(settings.mode is JsonTable) {
      settings.mode = Table
    }
  }
  let table = settings.table
  if settings.mode is (Columns | Rows) &&
    (
      settings.table_name is Some(_) ||
      table.definitions is Some(_) ||
      table.hide is Some(_) ||
      table.right is Some(_) ||
      table.order is Some(_) ||
      table.truncate is Some(_) ||
      table.noextreme is Some(_) ||
      table.wrap is Some(_)
    ) {
    return Invalid("option --table required for all --table-*")
  }
  if settings.mode is JsonTable && table.definitions is None {
    return Invalid(
      "option --table-columns or --table-column required for --json",
    )
  }
  Render(settings, operands)
}
