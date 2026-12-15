name = "cli/tar"

version = "0.1.23"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Create, list and extract uncompressed or gzip-compressed tar archives."

import {
  "cli/core@0.11.68",
  "moonbitlang/x@0.5.9",
}
