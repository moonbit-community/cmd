name = "cli/core"

version = "0.11.93"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Shared runtime core for cli command modules."

import {
  "cstoooo/terminfo@0.1.0",
  "moonbitlang/async@0.22.11",
  "moonbitlang/x@0.5.10",
  "cc06b/mooncry@0.95.0",
  "justjavac/crc32@0.1.1",
  "moonbit-community/unicode-data@0.9.0",
  "moonbit-community/unicodewidth@0.2.1",
  "moonbit-community/normalization@0.5.2",
  "moonbit-community/punycode@0.9.0",
}
