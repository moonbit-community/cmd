name = "cli/tput"

version = "0.1.1"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "Query or expand a compiled terminal capability."

import {
  "cli/core@0.11.29",
  "cstoooo/terminfo@0.1.0",
}
