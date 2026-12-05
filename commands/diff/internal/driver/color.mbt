///|
priv enum ColorRequest {
  Off
  Requested(String)
  Ready(@compare.PatchColors)
}

///|
async fn DiffSettings::output_colors(
  self : DiffSettings,
) -> @compare.PatchColors? {
  match self.colors {
    Off => None
    Ready(colors) => Some(colors)
    Requested(raw) => {
      let (colors, diagnostic) = @compare.PatchColors::parse(raw)
      self.colors = Ready(colors)
      if diagnostic.is_empty() {
        Some(colors)
      } else {
        @stdio.stderr.write(diagnostic)
        None
      }
    }
  }
}
