name = "cli/typst"

version = "0.1.9"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

preferred_target = "wasm"

description = "Typst typesetting command for MoonX."

// Select newer PPTX, OOXML and PDF libraries than the engine's minimums.
import {
  "moonbitlang/typst@0.2.0",
  "moonbitlang/pptx@0.4.2",
  "moonbitlang/pdflite@0.4.15",
  "moonbitlang/x@0.5.10",
}
