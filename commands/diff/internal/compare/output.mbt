///|
// Strategy: diff-byte-pipeline
priv struct PatchOutput {
  bytes : @buffer.Buffer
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
fn PatchOutput::new() -> PatchOutput {
  { bytes: @buffer.Buffer(), }
}

///|
// Headers use the existing byte-preserving argument representation. Source
// records append their original bytes directly without a text round trip.
fn PatchOutput::write_string(self : PatchOutput, text : String) -> Unit {
  self.bytes.write_bytesview(@bytere.bytes(text))
}
