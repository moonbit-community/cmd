name = "cli/wget"

version = "0.2.16"

readme = "README.md"

repository = "https://github.com/moonbit-community/cmd"

license = "Apache-2.0"

keywords = [ "command-line", "moonx", "wasm" ]

preferred_target = "wasm"

description = "wget command for MoonX."

import {
  "cli/core@0.11.41",
  "moonbitlang/async@0.22.11",
  "moonbitlang/x@0.5.9",
}
