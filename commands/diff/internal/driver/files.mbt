///|
async fn source(path : String) -> Bytes {
  if path == "-" {
    @stdio.stdin.read_all()
  } else {
    @fs.read_binary(path)
  }
}

///|
fn DiffSettings::display_name(
  self : DiffSettings,
  side : Int32,
  input : InputPath,
) -> String {
  self.labels.get(side).unwrap_or_else(() => @quoting.shell_name(input.name))
}

///|
async fn DiffSettings::identical(
  self : DiffSettings,
  left : String,
  right : String,
) -> Int32 {
  if self.report_identical {
    self.output.message("Files \{left} and \{right} are identical\n")
  }
  0
}

///|
async fn compare_files(
  task : Comparison,
  settings : DiffSettings,
  missing_left : Bool,
  missing_right : Bool,
) -> Int32 {
  let display_left = settings.display_name(0, task.left)
  let display_right = settings.display_name(1, task.right)
  let same_path = task.left.path == task.right.path &&
    !missing_left &&
    !missing_right
  let show_common = settings.shows_common() && !settings.brief
  if same_path && !show_common {
    return settings.identical(display_left, display_right)
  }
  let a = if missing_left { b"" } else { source(task.left.path) }
  let b = if missing_right {
    b""
  } else if same_path {
    a
  } else {
    source(task.right.path)
  }
  let identical = a == b
  let ed = settings.format is EditCommands(Ed) && !settings.brief
  let binary = (!identical || ed || show_common) &&
    !settings.text &&
    (a.find(b"\x00") is Some(_) || b.find(b"\x00") is Some(_))
  let incomplete = ed &&
    !binary &&
    (
      (!a.is_empty() && !a.has_suffix(b"\n")) ||
      (!b.is_empty() && !b.has_suffix(b"\n"))
    )
  async fn newline_errors() -> Int32 {
    for (bytes, name) in [(a, display_left), (b, display_right)] {
      if !bytes.is_empty() && !bytes.has_suffix(b"\n") {
        @stdio.stderr.text.write("diff: \{name}: No newline at end of file\n\n")
      }
    }
    2
  }
  let left = if !binary && (!identical || show_common) {
    @compare.lines(a)
  } else {
    []
  }
  let right = if identical {
    left
  } else if !binary {
    @compare.lines(b)
  } else {
    []
  }
  let script = if identical || binary {
    @compare.EditScript::{ changes: [], prefix: 0, }
  } else {
    @compare.edit_script(
      left,
      right,
      options=settings.comparison,
      context=settings.horizon,
      minimal=settings.minimal,
      speed_large_files=settings.speed_large_files,
    )
  }
  let changes = script.changes
  let differs = if binary {
    !identical
  } else {
    changes.iter().any(edit => @compare.meaningful(edit, settings.comparison))
  }
  if !differs && (!show_common || binary) {
    if incomplete {
      return newline_errors()
    }
    return settings.identical(display_left, display_right)
  }
  if settings.brief || binary {
    let word = if settings.brief { "Files" } else { "Binary files" }
    settings.output.message(
      "\{word} \{display_left} and \{display_right} differ\n",
    )
    return 1
  }
  let colors = if settings.format is Merge(_) &&
    left.is_empty() &&
    right.is_empty() {
    None
  } else {
    settings.output_colors()
  }
  let patch = match settings.format {
    Patch(context_format~, context~, functions~) => {
      let left_header = match settings.labels.get(0) {
        Some(label) => label
        None => header(task.left, context_format, missing=missing_left)
      }
      let right_header = match settings.labels.get(1) {
        Some(label) => label
        None => header(task.right, context_format, missing=missing_right)
      }
      @compare.unified(
        changes,
        context,
        @bytere.argument(left_header),
        @bytere.argument(right_header),
        function_lines?=functions.map(pattern => (left, pattern)),
        context_format~,
        colors?,
        options=settings.comparison,
        offset=script.prefix,
      )
    }
    Merge(formats) =>
      formats.render(left, right, script, options=settings.comparison)
    Columns(width~, common~) =>
      @compare.side_by_side(
        left,
        right,
        script,
        width~,
        colors?,
        common~,
        options=settings.comparison,
      )
    EditCommands(format) =>
      @compare.script_output(
        changes,
        format,
        options=settings.comparison,
        offset=script.prefix,
      )
    Plain =>
      @compare.normal(
        changes,
        colors?,
        options=settings.comparison,
        offset=script.prefix,
      )
  }
  settings.write_patch(task, patch)
  if !differs {
    return settings.identical(display_left, display_right)
  }
  if incomplete {
    newline_errors()
  } else {
    1
  }
}
