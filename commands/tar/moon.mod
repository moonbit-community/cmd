name = "cli/tar"

version = "0.1.12"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Create, list and extract uncompressed or gzip-compressed ustar archives."

import {
  "cli/core@0.11.57",
  "moonbitlang/x@0.5.9",
}
