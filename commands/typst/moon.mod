name = "cli/typst"

version = "0.1.8"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

preferred_target = "wasm"

description = "Typst typesetting command for MoonX."

// Override the older pptx and ooxml versions selected by Typst 0.1.18.
import {
  "moonbitlang/typst@0.1.18",
  "moonbitlang/pptx@0.4.2",
  "moonbitlang/pdflite@0.4.11",
  "moonbitlang/x@0.5.10",
}
