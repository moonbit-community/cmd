# cmd

Run command-line tools written in pure MoonBit as Wasm through MoonX.
Each published command is an independent `cli/<command>` module.

## Quick start

```sh
# Count words from standard input
printf 'hello world\n' | moonx cli/wc -w

# Search the current directory for a literal string
moonx cli/rg -F 'TODO' .

# Sort and deduplicate large JSON identifiers
printf '%s\n' '[9007199254740993,9007199254740992]' | moonx cli/jq -c 'unique'

# Show options and the installed command version
moonx cli/rg --help
moonx cli/rg --version
```

Use `--help` and `--version` on their own for any command. Short options
depend on the tool. For example, `grep -h` hides filenames and `sort -V`
sorts by version.

Use `moonx cli/<command>@<version>` to pin a release. The READMEs describe
this checkout, which can include changes beyond the published packages.
To run the checkout directly, start at the workspace root.

```sh
MOON_HOME="$HOME/.moon-accounts/cli" moon run --target wasm --release commands/wc -- -l README.mbt.md
```

## Features

The workspace contains 105 commands. Of these, 104 have published packages.
`timeout` runs from the workspace only. The links below open each command's
examples and options. See the [compatibility guide](docs/compatibility.md#command-support)
for Linux, macOS and Windows support, including Linux-only system queries.

| Task | Commands |
| --- | --- |
| Text processing | [awk](commands/awk/README.md), [cat](commands/cat/README.md), [column](commands/column/README.md), [comm](commands/comm/README.md), [cut](commands/cut/README.md), [echo](commands/echo/README.md), [expand](commands/expand/README.md), [fmt](commands/fmt/README.md), [fold](commands/fold/README.md), [grep](commands/grep/README.md), [head](commands/head/README.md), [join](commands/join/README.md), [nl](commands/nl/README.md), [paste](commands/paste/README.md), [printf](commands/printf/README.md), [rev](commands/rev/README.md), [rg](commands/rg/README.md), [sed](commands/sed/README.md), [sort](commands/sort/README.md), [tac](commands/tac/README.md), [tail](commands/tail/README.md), [tee](commands/tee/README.md), [tr](commands/tr/README.md), [unexpand](commands/unexpand/README.md), [uniq](commands/uniq/README.md), [wc](commands/wc/README.md) |
| Comparison and splitting | [cmp](commands/cmp/README.md), [csplit](commands/csplit/README.md), [diff](commands/diff/README.md), [patch](commands/patch/README.md), [split](commands/split/README.md) |
| Data and encoding | [base32](commands/base32/README.md), [base64](commands/base64/README.md), [hexdump](commands/hexdump/README.md), [jq](commands/jq/README.md), [jqlog](commands/jqlog/README.md), [od](commands/od/README.md), [strings](commands/strings/README.md), [xxd](commands/xxd/README.md) |
| Files and paths | [basename](commands/basename/README.md), [chmod](commands/chmod/README.md), [cp](commands/cp/README.md), [df](commands/df/README.md), [dirname](commands/dirname/README.md), [du](commands/du/README.md), [find](commands/find/README.md), [install](commands/install/README.md), [ln](commands/ln/README.md), [ls](commands/ls/README.md), [mkdir](commands/mkdir/README.md), [mktemp](commands/mktemp/README.md), [mv](commands/mv/README.md), [pwd](commands/pwd/README.md), [readlink](commands/readlink/README.md), [realpath](commands/realpath/README.md), [rm](commands/rm/README.md), [rmdir](commands/rmdir/README.md), [stat](commands/stat/README.md), [touch](commands/touch/README.md), [tree](commands/tree/README.md), [truncate](commands/truncate/README.md), [unlink](commands/unlink/README.md) |
| Checksums and compression | [cksum](commands/cksum/README.md), [gunzip](commands/gunzip/README.md), [gzip](commands/gzip/README.md), [md5sum](commands/md5sum/README.md), [sha1sum](commands/sha1sum/README.md), [sha256sum](commands/sha256sum/README.md), [sha512sum](commands/sha512sum/README.md), [tar](commands/tar/README.md), [unzip](commands/unzip/README.md), [zcat](commands/zcat/README.md), [zip](commands/zip/README.md) |
| System information | [free](commands/free/README.md), [groups](commands/groups/README.md), [hostname](commands/hostname/README.md), [id](commands/id/README.md), [nproc](commands/nproc/README.md), [ps](commands/ps/README.md), [uname](commands/uname/README.md), [uptime](commands/uptime/README.md), [whoami](commands/whoami/README.md) |
| Terminal and signal queries | [clear](commands/clear/README.md), [kill](commands/kill/README.md), [tput](commands/tput/README.md), [tty](commands/tty/README.md) |
| Numbers and time | [date](commands/date/README.md), [expr](commands/expr/README.md), [seq](commands/seq/README.md), [sleep](commands/sleep/README.md) |
| Environment and execution | [env](commands/env/README.md), [false](commands/false/README.md), [make](commands/make/README.md), [printenv](commands/printenv/README.md), [sh](commands/sh/README.md), [test](commands/test/README.md), [timeout](commands/timeout/README.md), [true](commands/true/README.md), [which](commands/which/README.md), [xargs](commands/xargs/README.md), [yes](commands/yes/README.md) |
| Network and serving | [curl](commands/curl/README.md), [serve](commands/serve/README.md), [wget](commands/wget/README.md) |
| Typesetting | [typst](commands/typst/README.md) |

## Documentation

- [Command compatibility and limits](docs/compatibility.md)
- [Shared MoonBit libraries](core/README.md)
- [Development and testing](tests/README.md)
- [Design decisions](docs/adr/README.md)
- [Algorithms and performance](docs/performance/README.md)
- [Release acceptance](tests/release/README.md)
- [Changelog](CHANGELOG.md)
