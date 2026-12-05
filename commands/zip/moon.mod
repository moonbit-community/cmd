name = "cli/zip"

version = "0.1.3"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Create ZIP archives containing files and directories."

import {
  "cli/core@0.11.39",
  "justjavac/crc32@0.1.1",
}
