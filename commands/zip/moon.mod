name = "cli/zip"

version = "0.1.10"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Create and edit ZIP archives containing files and directories."

import {
  "cli/core@0.11.93",
  "justjavac/crc32@0.1.1",
}
