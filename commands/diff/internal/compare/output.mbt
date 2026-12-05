///|
// Strategy: diff-byte-pipeline
priv struct PatchOutput {
  bytes : @buffer.Buffer
  colors : PatchColors?
}

///|
fn Line::output_value(self : Line, options : CompareOptions) -> BytesView {
  if options.strip_trailing_cr &&
    self.terminated &&
    self.value.has_suffix(b"\r") {
    self.value[:self.value.length() - 1]
  } else {
    self.value
  }
}

///|
fn PatchOutput::new(colors? : PatchColors) -> PatchOutput {
  { bytes: @buffer.Buffer(), colors, }
}

///|
fn PatchOutput::paint(self : PatchOutput, ink : Ink) -> Unit {
  put_color(self.bytes, self.colors, ink)
}

///|
fn PatchOutput::colored_text(
  self : PatchOutput,
  ink : Ink,
  text : String,
) -> Unit {
  self.paint(ink)
  self.write_string(text)
  self.paint(Reset)
}

///|
// Headers use the existing byte-preserving argument representation. Source
// records append their original bytes directly without a text round trip.
fn PatchOutput::write_string(self : PatchOutput, text : String) -> Unit {
  self.bytes.write_bytesview(@bytere.bytes(text))
}

///|
fn PatchOutput::function_heading(self : PatchOutput, line : BytesView) -> Unit {
  let mut first = 0
  while first < line.length() && whitespace(line[first]) {
    first += 1
  }
  // The GNU header limit counts original bytes and can split a UTF-8 character.
  let mut end = first + (line.length() - first).min(40)
  while end > first && whitespace(line[end - 1]) {
    end -= 1
  }
  self.bytes.write_byte(b' ')
  self.bytes.write_bytesview(line[first:end])
}
