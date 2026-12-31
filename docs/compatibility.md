# Compatibility

This guide describes the 106 command modules in the current workspace.
Each command runs as Wasm. Availability of host metadata, terminal queries
and process operations varies across Linux, macOS and Windows.

## Workspace and published packages

Run a published command with `moonx cli/<command>`. Check its version with
`--version` or pin one with `moonx cli/<command>@<version>`. The unversioned
examples use the local registry index. Refresh it with `moon update`.
[timeout](../commands/timeout/README.md) runs only from the workspace.

The [December 31 toolchain update](../CHANGELOG.md#2026-12-31) changes how
generated interfaces describe types with private fields. For example,
`cli/jq/engine` exposes `type Filter` and `cli/serve/static_files` exposes
`type Directory`. Existing constructors and methods keep their signatures.

The [December 23 release](../CHANGELOG.md#2026-12-23) introduced these
behaviors. Check the installed version before using them.

| Command | First version | What changed |
| --- | --- | --- |
| `grep` | 0.3.19 | `-P` supports a single trailing lookahead without repetition. |
| `jq` | 0.2.22 | Decimal literals retain their precision in comparisons, sorting, grouping and array searches. |
| `jqlog` | 0.2.18 | The same decimal comparisons apply to each JSON line. |
| `make` | 0.2.20 | `.ONESHELL` shares a shell across one target's recipe lines. Order-only prerequisites, global `override` and `private`, and the `info`, `warning` and `error` functions are supported. |
| `tar` | 0.1.32 | Uncompressed listings can exceed 64 MiB of member data. |

The [frozen manifest](../tests/release/latest.json) records the November 28
versions and direct dependencies. [Release acceptance](../tests/release/README.md)
can reuse the frozen expectations with the versions declared by the selected
checkout. The original run resolved every coordinate through MoonX on Linux,
macOS and Windows and compared the Linux artifacts with pinned references.
[November 28 acceptance](https://github.com/moonbit-community/cmd/actions/runs/46149462673).

The [publication workflow](../tests/release/README.md#publish) accepts
`all` or one releasable module. Full runs process `cli/core` first and wait for
new dependency versions to become visible in the registry before continuing.
Versions already published at the declared coordinate are skipped.
Publication runs queue before planning. After a full run, MoonX acceptance
retries missing Wasm binaries and checksum files at the exact requested
versions on all three platforms. A checksum mismatch fails immediately.

### Changes since the November 28 release

These examples identify the first versions with selected behavior changes.

| Operation | November 28 behavior | First version with the change |
| --- | --- | --- |
| Pipe input to `rg PATTERN` | `rg@0.1.5` requires `-` for stdin. | `rg@0.1.6` selects redirected stdin on Linux and macOS. |
| Run another reader after `head` on the same regular stdin | `head@0.2.8` can consume bytes past a positive count. | `head@0.2.9` leaves the next byte available. |
| Pad multiple `wc` counts on regular stdin | `wc@0.2.10` uses a minimum width of seven. | `wc@0.2.11` sizes columns using the file length on Linux and macOS. |
| Create POSIX output files | `tee@0.2.7`, `curl@0.2.10` and `wget@0.2.10` request `0644` before umask. | `tee@0.2.8`, `curl@0.2.11` and `wget@0.2.11` request `0666` before umask. |
| Read one ZIP member | `unzip@0.1.0` validates the full archive. A missing name makes `-p` exit 1 before output. | `unzip@0.1.1` decodes selected members. With a partial match, `-p` writes the matching data and exits 11. |

## Command support

Select a group for supported behavior and limits. Each command name links to
its README. Use `--help` for the command's own usage summary. The
[option inventory](upstream-options.md) counts declared spellings, including
options that report an unavailable operation.

[Text processing](#text-processing) · [Comparison and splitting](#comparison-and-splitting) · [Data and encoding](#data-and-encoding) · [Files and paths](#files-and-paths) · [Checksums and compression](#checksums-and-compression) · [System information](#system-information) · [Terminal and signal queries](#terminal-and-signal-queries) · [Numbers and time](#numbers-and-time) · [Environment and execution](#environment-and-execution) · [Network and serving](#network-and-serving) · [Typesetting](#typesetting)

Detailed notes cover [file operations](#filesystem-and-cleanup), [find](#find-expressions),
[tree](#tree-rules-and-metadata), [tar](#tar-archive-limits), [zip](#zip-creation-limits),
[unzip](#zip-extraction), [awk](#awk-limits), [rg](#rg-profile), [diff](#diff-output),
[HTTP transfers](#http-transfers), [checksums](#checksum-lists) and [gzip](#gzip-streams).

### Text processing

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [awk](../commands/awk/README.md) | GNU Awk 5.4.1 profile with UTF-8 and byte input, EREs, functions, CSV, `-E`, `AWKPATH`, `-i`, standalone `@include`, `-W`, local `getline` and file redirection. | See [awk limits](#awk-limits) for the pull reader, sandbox and field behavior. |
| [cat](../commands/cat/README.md) | Streaming concatenation, line numbering and visible byte formatting. | `-v` distinguishes a tab from `0x89` (`M-^I`). `-u` has no effect. |
| [column](../commands/column/README.md) | Grid and named tables, column limits, hiding, ordering, right alignment, repeated headings and JSON. Tree output joins row and parent IDs and nests JSON children. Repeated `-C` definitions set per-column flags, width hints and JSON value types. Text tables support truncation, wrapping, outlier-aware sizing and full-width padding. Grid and table alignment use display cells, including UTF-8 and ANSI escapes. Blank lines are supported. | Terminal dimensions use `COLUMNS` and `LINES` with an 80 by 24 fallback. Numeric JSON fields require valid numeric input. A text table can exceed the requested width when its minimum column widths and separators cannot fit. |
| [comm](../commands/comm/README.md) | Three-column sorted comparison, custom delimiters and totals. `--check-order` also checks fully paired inputs. | C and C.UTF-8 byte ordering. |
| [cut](../commands/cut/README.md) | Byte, character and field lists separated by commas, spaces or tabs, multibyte delimiters, blank runs (`-w`, `-F`, `--whitespace-delimited=trimmed`) and NUL records. | `-c` counts UTF-8 scalars in UTF-8 locales. `-b -n` preserves whole characters. |
| [echo](../commands/echo/README.md) | Argument joining, byte escapes and POSIXLY_CORRECT behavior. | No ordinary -- terminator; metadata options are standalone-only. |
| [expand](../commands/expand/README.md) | Tab expansion with fixed or custom stops and initial-only mode. An unterminated line continues across files. | Byte positions in C and display cells in UTF-8 locales. |
| [fmt](../commands/fmt/README.md) | Paragraph reflow, goal/width, indentation, prefixes and spacing modes. | C-locale bytes. |
| [fold](../commands/fold/README.md) | Byte and display-column wrapping with whitespace breaks. | UTF-8 locales preserve scalar boundaries. |
| [grep](../commands/grep/README.md) | BRE, ERE, literal search and the regular subset of `-P` with ASCII class escapes, per-file limits, context and NUL output. `-r` follows operand links and `-R` follows descendant links with cycle detection. Supports ordered include/exclude rules, directory and device selection, aligned prefixes, line-buffered output and GNU `--color`/`--colour` styling with `GREP_COLORS`. Context groups span file operands, `-L` retains the search exit status and `-f` distinguishes an empty file from a blank pattern. | `-P` accepts one trailing positive or negative lookahead with no repetition on either side. Other lookaround, alternation, lazy quantifiers and backreferences are rejected. Automatic color requires verified terminal stdout. Byte matching in C and scalar matching in UTF-8 locales, with original byte offsets. |
| [head](../commands/head/README.md) | Line/byte prefixes, repeated stdin operands, negative counts, `--silent` headers and NUL records. A regular stdin file retains its position after a positive count. | Finite Int64 counts. |
| [join](../commands/join/README.md) | Field joins with `-1`, `-2` or `-j`, all matching pairs for repeated keys, unpaired rows, headers and order checks. | C and C.UTF-8 byte ordering, with ASCII uppercase keys for `-i`. |
| [nl](../commands/nl/README.md) | Page and section numbering, basic regular expressions for header, body and footer lines, width and separators. | Byte-oriented matching and delimiters. |
| [paste](../commands/paste/README.md) | Parallel and serial joining, delimiter cycles and NUL records. Serial mode opens one file at a time. | Byte delimiters. |
| [printf](../commands/printf/README.md) | Format reuse, numeric conversions, byte escapes and shell quoting. `\c` stops format reuse. | Fixed numeric/C-locale profile. |
| [rev](../commands/rev/README.md) | Reverse Unicode scalars in UTF-8 locales and ASCII characters in the C locale. | Newline records by default, NUL records with `-0`. Buffers one record. |
| [rg](../commands/rg/README.md) | Unicode regex, ignore/glob/type filters, preprocessing, JSON and gzip search. | Explicit stdin on Windows. Single-threaded search. PCRE2, mmap and compression formats beyond gzip need separate implementations. |
| [sed](../commands/sed/README.md) | Scripts from `-e` and `-f` run in argument order. BRE/ERE substitution, ASCII case conversion, transliteration, hold space, branches and multiline editing. Addresses include `0,/RE/`, `first~step`, `,+N`, `,~N` and case-insensitive `/RE/I`. `--posix` restricts subsequent scripts and regex syntax. It shares the `N` end-of-input rule with `POSIXLY_CORRECT`. `--debug` prints the program, execution trace and byte offsets of captures on stdout. `--sandbox` rejects file and execution commands and flags with GNU script locations. `l` supports configurable wrapping. `q N` and `Q N` set the exit status, `F` prints the filename and `z` clears pattern space. `-f -` reads a script from stdin. `-s` resets state per file, `-z` selects NUL records and `-u` limits input read-ahead. | Byte-oriented regexes. Script file and shell operations, multiline regex modifiers and in-place editing are unavailable. In-place editing requires ownership and mode preservation. Memory depends on the script. |
| [sort](../commands/sort/README.md) | Key offsets can extend past the field. Local modifiers override inherited ordering. `-h` compares unit ranks and exact decimals. `-c` preserves record bytes and delimiters in disorder reports. Supports `--debug` key spans, stable ties, merging, external runs and NUL-delimited input filenames with `--files0-from`. | `--parallel` validates a worker limit and uses one worker. External compression is unavailable. Version ordering covers GNU punctuation, dot names, numeric ties and filename extensions. C/C.UTF-8 byte order, accounted buffer and output identity limits. |
| [tac](../commands/tac/README.md) | Reverse records with fixed or regex separators. | Regex mode uses whole-input memory; stdin may need temporary storage. |
| [tail](../commands/tail/README.md) | Signed line and byte counts, multiplier suffixes, historical counts, ordered headers, descriptor and name following, `--retry`, `--max-unchanged-stats` and repeated Linux `--pid` with a final read. | `--debug` reports polling. Name following supports regular files on Linux and macOS. Windows needs comparable identities. Writer tracking requires visible Linux procfs entries. Standard input ends at EOF. |
| [tee](../commands/tee/README.md) | Multiple output sinks, append, `-i` interrupt handling and attached `--output-error[=MODE]` policies. | A broken pipe under the default policy reports an error and exits with status 2. Use `-p` to continue writing to other outputs. |
| [tr](../commands/tr/README.md) | Byte translation, deletion, squeezing, complement and truncation. With `-t`, an empty SET2 leaves the input unchanged. | C/C.UTF-8 byte classes. |
| [unexpand](../commands/unexpand/README.md) | Leading or all-blank tab conversion with custom stops. Pending blanks carry across files. | Byte positions in C and display cells in UTF-8 locales. |
| [uniq](../commands/uniq/README.md) | Adjacent deduplication, counts and groups. With `-z`, embedded newlines separate fields. Field skips precede byte skips and width limits. Large counts stop at the record end. | No global deduplication; C-locale bytes. |
| [wc](../commands/wc/README.md) | In the C locale `-w` recognizes only the six ASCII whitespace bytes, matching GNU `wc` with `POSIXLY_CORRECT=1`. Byte, character, word, line and display-width counts, totals and NUL-separated file lists. `--debug` reports the WebAssembly SIMD128 backend when line counting selects it. GNU option abbreviations and operand order are supported. | UTF-8 locale names select Unicode. Regular stdin position can differ from GNU. |

### Comparison and splitting

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [cmp](../commands/cmp/README.md) | Byte comparison with skip/limit, quiet and list modes. List positions count from 1 after the skips. | C-byte diagnostics. |
| [csplit](../commands/csplit/README.md) | Numeric and regex splits, repeats, suffixes and fragment cleanup. Regex addresses test acceptance even for ambiguous captures. | No overwrite; Windows path-name and temporary-storage boundaries. |
| [diff](../commands/diff/README.md) | Normal, unified, context, side-by-side, ed and RCS diffs and directory recursion. Context includes unchanged lines at the edges of the input. `--from-file` and `--to-file` compare one fixed operand to each named operand in order and return the highest status. `-x` and `-X` exclude entry basenames at each level, and `-S` selects the first top-level filename. Empty exclusion filenames report a missing file across platforms. `-d` requests minimal edits and `--horizon-lines` retains matching edge lines. `-E` compares tab expansion, `-t` displays expanded tabs, `--tabsize` selects the stops and `-T` aligns output markers. `--suppress-blank-empty` trims the layout of empty records. | Whole-input memory; device-metadata boundaries. |
| [patch](../commands/patch/README.md) | Unified, context and normal diffs with byte-preserving line payloads, offsets, fuzz, loose whitespace, CRLF handling, direction controls, `-D`, reject formats, read-only policies, backup naming, `-b` and mismatch backups and `-E` removal after a clean match. | Noninteractive defaults. Backups request mode `0600`. Use `--dry-run` or `-o -` for existing content changes. Named output, existing explicit reject files and Git binary, mode or rename patches are unsupported. |
| [split](../commands/split/README.md) | Line, byte, record and chunk splitting. Numeric and hex suffix starts attach to the long option with `=`. `-t` accepts a single byte or `\0`. Round-robin fragments can arrive before the record ends. `--verbose` announces files and filters on stdout. | No existing-output replacement; spooling and child permissions may apply. |

### Data and encoding

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [base32](../commands/base32/README.md) | RFC 4648 Base32 encoding and decoding; wrapping and garbage filtering. | Uppercase alphabet. Decoding requires a successful whole-input read and preserves the decoded prefix on malformed input. |
| [base64](../commands/base64/README.md) | Streaming Base64 encoding and decoding; wrapping and garbage filtering. | Standard alphabet and canonical tail bits. Absent final padding is accepted. Incomplete explicit padding fails. |
| [hexdump](../commands/hexdump/README.md) | Canonical/custom dumps, offsets, duplicate suppression across files and optional `-L[WHEN]` colors. | Fixed numeric profile; forward stdin discard is an extension. |
| [jq](../commands/jq/README.md) | `--run-tests` accepts ordinary filter/input/result blocks. Debugging shows MoonBit expressions and evaluation events. A bare `@` is a filter syntax error. JSON filters, Unicode string slices, stable key sorting, lexical functions, modules, stream events, `any`/`all`, `isempty` and `add` over generators, dynamic membership, type selectors, numeric decomposition and scaling, hyperbolic functions, ASCII escaping and NUL-terminated output. `$ARGS` exposes ordered positional and named bindings. `--rawfile` reads a whole string and `--slurpfile` reads consecutive JSON values. | Filter language subset. Decimal literals compare by value even beyond 2^53. Arithmetic and numeric functions use binary64. |
| [jqlog](../commands/jqlog/README.md) | JSONL filtering with compact results and per-line evaluation through the same jq slicing and decimal comparison rules. A bare `@` is a filter syntax error. | Emits complete records before EOF and accepts a final unterminated record. Skips invalid JSON. Malformed UTF-8 is replaced in files and ends stdin processing with status 2. No module/input effects. |
| [od](../commands/od/README.md) | Typed byte dumps with offsets and limits across files. A bare `-w` selects 32 bytes. Octal and hexadecimal fields use zero padding. Decimal fields use spaces. | Fixed Linux numeric profile, C locale. |
| [strings](../commands/strings/README.md) | 7-bit and 8-bit runs, fixed-width units, whitespace, character minimums, byte offsets and Binutils 2.44 Unicode display. `-d` and `-T` select initialized sections in ELF, Intel PE/COFF, Intel HEX, S-record and Tektronix files. UTF-8 `@file` arguments expand before option parsing and may contain nested response files. Unknown targets and objects without readable sections fall back to whole-file scanning. | Highlighting uses plain escapes when stdout cannot be identified as a terminal. Usage diagnostics use the workspace convention. Target-specific BFD plugins require additional readers. |
| [xxd](../commands/xxd/README.md) | Hex, binary and C include output, decimal offsets, uppercase C identifiers, EBCDIC, zero-row folding with the last row preserved, reverse conversion and forced ANSI byte colors with `-R always`. | `-R auto` stays off until stdout terminal detection is available. Forced color preserves all 256 columns on wide rows where Vim 9.1.0000 truncated output. Backward stdin seek and existing-output identity and mode have documented limits. |

### Files and paths

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [basename](../commands/basename/README.md) | Lexical basename and literal suffix removal; multiple and NUL-separated output. | No filesystem lookup. |
| [chmod](../commands/chmod/README.md) | POSIX octal modes, complete regular-file assignments including mixed octal and symbolic clauses, GNU link traversal, dereference controls and identity-based root protection. Silent mode continues after access failures. `-c` fails before mutation because reading the old bits is unavailable. | Reading old or reference modes, setting macOS symlink modes and changing Windows permissions remain unavailable. |
| [cp](../commands/cp/README.md) | With `-RHu`, update checks use the nested link’s own timestamp. New files and trees, ordered attributes and context requests, target directories, `--parents`, recursive skips, POSIX symbolic links, attributes-only copies, special-file streams, explicit sparse writes and transfer diagnostics. Linux `-x` uses procfs. Single-source POSIX `--remove-destination` can detach a file or link. | Use `--no-preserve=mode` for new files and directories. Automatic sparse and clone modes use buffered copying. Required cloning, hard links, ordinary in-place overwrite, metadata preservation, backups and recursive detachment are unavailable. Directory links require a trusted destination. |
| [df](../commands/df/README.md) | Linux mount source, type, visible mount label and original `file` operand, including bind-mounted procfs aliases. With no operands it lists mounts. `-t`, `-x`, `-l`, `-a` and `--total` filter or summarize those records. | Requires procfs. Capacity needs filesystem statistics. |
| [dirname](../commands/dirname/README.md) | Lexical parent paths for multiple operands; NUL-separated output. | No physical path resolution. |
| [du](../commands/du/README.md) | Apparent size sums file and symlink lengths. A directory contributes its children's sizes and zero bytes of its own. Also supports inode counts, per-operand depth limits, thresholds, byte-preserving exclusion lists, NUL-delimited UTF-8 operands, missing-file diagnostics for empty list filenames, latest timestamps, separate directory totals, human-readable units, signed byte thresholds and POSIX duplicate suppression. Block sizes accept GNU numeric prefixes, binary and decimal suffixes and the full unsigned 64-bit range. | Invalid UTF-8 path operands from `--files0-from` are diagnosed by record number. Default disk usage needs allocated block counts. Linux `-x` uses procfs to skip files and directories on other devices. Without device IDs, `-x` can count files and directories with no included children. On Windows, recursive traversal requires `-l` and physical traversal. |
| [find](../commands/find/README.md) | Traverse paths, filter by name, type, age or size, format results and run actions on matching entries. | Some tests need Linux procfs or file identities. See [find expressions](#find-expressions) for link traversal, diagnostics and command execution. |
| [install](../commands/install/README.md) | POSIX regular files, octal and symbolic modes. `-t` selects a directory, `-D` creates missing parents and `-T` uses the destination as given. `-C` installs missing or different files. `--debug` adds copy method details to `-v`. `-b`, `--backup` and `-S` support simple, numbered and existing backups and both backup environment variables. Distinct hard links and symlinks can be replaced. Context options follow the pinned build’s ordered warnings. A simple backup cannot replace a source alias. Recovery after a failed exclusive open preserves an occupied destination. | Equal contents under `-C` require unavailable permission and ownership metadata and leave the destination intact with status 1. Partial updates to existing directories and preservation of unmentioned set-ID bits are limited. Changing owner or group, preserving file times, stripping, copy offload, reflinks and Windows permission changes are unavailable. Replacement requires identifiable entries and caller-controlled directories. Reusing the source symlink as its own destination is refused. |
| [ln](../commands/ln/README.md) | POSIX symbolic links, physical relative targets, replacement and backups. `-S` enables backups. Empty suffixes use `~`. Backup names honor `SIMPLE_BACKUP_SUFFIX` and `VERSION_CONTROL`. Existing hard-linked backups retain the old file. Recovery requires a vacant name. | `-L`, `-P`, `-d` and `-F` leave symbolic linking unchanged. An unresolved target link needs readlink for `-sr`. Hard links and Windows creation need additional host support. |
| [ls](../commands/ls/README.md) | UTF-8 bytewise name sorting in the C locale, layouts, quoting, ignore and hide patterns, backup suppression, file-type indicators, NUL-delimited names, directories-first and directory order, version, extension, width, timestamp and size sorting, explicit colors and the pinned build’s `?` security-context column. Size units apply only to size columns. `--block-size` validates every supplied value in option order. Dired selects long layout and time styles are validated when timestamps are requested. `--hyperlink` emits OSC 8 file URLs for names and directory headers. | Long listings require owner, inode and mode metadata. Terminal auto-detection, hostnames outside Linux and unresolved readlink targets need host APIs. |
| [mkdir](../commands/mkdir/README.md) | Multiple directories, parents and supported POSIX leaf modes. `-p` creates intervening directories even with a final `.` or `..`. `-Z` and bare `--context` use normal labeling. An explicit context warns and continues, as in the pinned build without SELinux or SMACK. | No Windows mode setting or complete umask/parent-mode parity. |
| [mktemp](../commands/mktemp/README.md) | Exclusive temporary files and directories with templates and suffixes. `-p DIR` requires a value and `--tmpdir[=DIR]` accepts an attached value. `-t` gives `TMPDIR` precedence and rejects directory separators in the template. | `-u` and `--dry-run` print an available name without reserving it. |
| [mv](../commands/mv/README.md) | Rename, explicit target directories, stripped source slashes, --no-copy, overwrite/update selection and simple or numbered backups. Default labeling takes no argument. `--debug` reports renames, backup names and skips. Backups honor `VERSION_CONTROL` and `SIMPLE_BACKUP_SUFFIX`. A failed --no-copy rename retains the backup at its backup name. `--exchange` checks operands, backup conflicts and overwrite policies, including a declined prompt or a successful skip. POSIX simple backups can already be hard links to the old destination. Ordinary rollback requires a vacant name. | Swapping entries requires a public atomic exchange primitive. No cross-filesystem fallback; Windows link restrictions; equal-time `-i` / `-u` use file identities on POSIX. |
| [pwd](../commands/pwd/README.md) | Physical or validated logical working-directory paths. | Invalid logical PWD falls back to the runtime directory. |
| [readlink](../commands/readlink/README.md) | Existing, all-but-last and missing-component canonicalization, NUL and no-newline output, verbose and silent diagnostics. `-f` permits a missing final name followed by slashes. | Stored targets and unresolved symbolic links need readlink. |
| [realpath](../commands/realpath/README.md) | Physical (`-P`), logical (`-L`) and lexical (`-s`) resolution for operands and relative bases. The last mode wins. `-E` accepts a missing leaf with trailing slashes and rejects a slash after a regular file. `-sE` also permits a missing suffix without a following `..` or final `.`. | Physical link resolution depends on public host APIs. |
| [rm](../commands/rm/README.md) | File and tree removal, ordered `-f`/`-i`/`-I`/`--interactive` prompts, root protection and `--one-file-system` on files, links and flat directories. | Recursive `--one-file-system` with a nested directory needs public filesystem device IDs. A directory replacing a file during `-i` confirmation survives. A different file at the same name can still be removed. Earlier removals remain in effect. |
| [rmdir](../commands/rmdir/README.md) | Empty-directory removal and upward parent removal. | POSIX symlink and Windows junction behavior differ. |
| [stat](../commands/stat/README.md) | File types, names, entry sizes, local and epoch timestamps from the same read per field, block-size units and dereference. Field widths support left alignment and numeric zero padding. Linux procfs supplies `%i`, `%d`, `%D`, `%Hd` and `%Ld` for readable files and directories. | `--printf` interprets byte escapes. macOS directory size, allocated blocks, special-file device numbers, filesystem statistics and non-default cache policies require additional host support. |
| [touch](../commands/touch/README.md) | Create missing files, skip with `-c`, accept historical `-f` and select the link itself with `-h`. A missing `-h` operand stays absent. | Existing files and links require a public timestamp setter. |
| [tree](../commands/tree/README.md) | Text, JSON, XML and HTML trees from directories, slash-separated paths or tab-indented lists. Supports sorting, filtering, pruning, directory rules, descriptions, timestamps, type indicators, terminal hyperlinks, output files and HTML fragments. Linux procfs supplies `-x`, `--inodes` and `--device`. | See [tree rules and metadata](#tree-rules-and-metadata). `--charset` selects guides and encoding labels without transcoding names. HTML retains the project header, footer and escaping rules. Missing listings use a structured error entry. |
| [truncate](../commands/truncate/README.md) | Path-based zero truncation, sparse creation and extension, GNU size suffixes, bounds, rounding and relative reference sizes. `-o` supports zero units and `-c` skips missing targets. | Nonzero I/O block counts require the target’s preferred block size. Reducing an already-open file needs handle truncation. Growth assumes exclusive access. |
| [unlink](../commands/unlink/README.md) | One file or symlink removal. | No directories or multiple operands. |

### Checksums and compression

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [cksum](../commands/cksum/README.md) | POSIX CRC, IEEE CRC-32, digest manifests and GNU option ordering. A selected tag width can persist across lists. | `--debug` names the Wasm CRC implementation. Raw output requires a single input. |
| [gunzip](../commands/gunzip/README.md) | Streaming multi-member decompression, integrity tests and GNU file listings. Errors take precedence over warnings across inputs. `-S` handles input suffix lookup. Recursive tests and listings select recognized suffixes. `-tv` reports verification on stderr. | Corruption can leave a decoded prefix. Named-file replacement requires metadata operations. |
| [gzip](../commands/gzip/README.md) | Streaming levels 1–9, named members, checked multi-member decompression and GNU `-l`/`-v` reporting. A later warning preserves an earlier failure. `-r` visits entries in filesystem order. Decompression, tests and listings try `--suffix`, `.gz`, `.z`, `-z` and `.Z` for an unsuffixed missing input. | Named compression and decompression use `-c`. Windows cannot read a redirected stdin file's modification time. |
| [md5sum](../commands/md5sum/README.md) | Streaming MD5 and checksum manifest verification. | Binary and text markers preserve file bytes. The first untagged record sets the filename layout across lists. |
| [sha1sum](../commands/sha1sum/README.md) | Streaming SHA-1 and checksum manifest verification. | Binary and text markers preserve file bytes. The first untagged record sets the filename layout across lists. |
| [sha256sum](../commands/sha256sum/README.md) | Streaming SHA-256 and checksum manifest verification. | Binary and text markers preserve file bytes. The first untagged record sets the filename layout across lists. |
| [sha512sum](../commands/sha512sum/README.md) | Streaming SHA-512 and checksum manifest verification. | Binary and text markers preserve file bytes. The first untagged record sets the filename layout across lists. |
| [tar](../commands/tar/README.md) | GNU tar create, list, extract, append, update, concatenate, delete, content comparison, verification, default streams, gzip by suffix, header metadata, warning controls, selection, index files, record padding and concatenated archives with `-i`. | Edits require a regular uncompressed file. Append and update reject input failures before opening the index for writing. Uncompressed listings skip payloads. Buffered archives and record sizes are limited to 64 MiB. See [tar archive limits](#tar-archive-limits). |
| [unzip](../commands/unzip/README.md) | Info-ZIP member selection, `-L`/`-LL` ASCII name conversion, comments, CRC verification before extraction, basename extraction and `-c` output. ZipInfo supports names, short, medium and long listings, sortable times and selected totals. Partial `-p` matches emit the selected data and return 11. | 64 MiB each for the archive and selected payload. Extraction creates files and directories in a caller-controlled tree. `-o`, `-u`, `-f` and `-B` permit staged regular-file replacement. `-a` and `-aa` use Unix text conversion on all platforms. ZipInfo attributes cover Unix and DOS conventions. ZIP times fall back to UTC when the system timezone file is unavailable and `TZ` is unset. |
| [zcat](../commands/zcat/README.md) | Gzip decompression to stdout with a combined exit status across inputs, suffix lookup with `-S`, recursive input with `-r` and validated size listings with `-l`. The last of `--verbose` and `--silent` controls reporting. | Partial output can precede a corruption error. |
| [zip](../commands/zip/README.md) | Info-ZIP path and date selection, stdin names, read-only previews including `-d` and `-U`, text conversion, comments, Store and Deflate, data descriptors, progress and custom `-T -TT` verification. | Portable relative names. Explicit updates, deletion and copy support classic single-volume archives. See [ZIP creation limits](#zip-creation-limits). |

### Numbers and time

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [date](../commands/date/README.md) | UTC and local formatting, `-f` batch input from files or stdin, file modification times, RFC 3339, Gregorian and ISO week dates across year zero, ISO parsing with explicit zone offsets, decimal `@SECONDS` with a dot or comma rounded down to nanoseconds, fractional digits such as `%3N` and `%6N`, TZif and recurring POSIX rules through the calendar limits. | Rejects DST gaps and folds. `--resolution` reports the runtime clock resolution. `--debug` describes the resulting instant. Relative-date grammar is partial. Clock setting needs host support. |
| [expr](../commands/expr/README.md) | Integer/string expressions and BRE matching/captures. Skipped operands of `&` and `\|` are parsed without evaluation. | Finite expression grammar and C-byte semantics. |
| [seq](../commands/seq/README.md) | Numeric ranges with a nonzero increment, custom separators, decimal precision from the first value and increment, equal width including leading zeroes and printf formatting. | Fixed numeric profile and bounded precision/exponents. |
| [sleep](../commands/sleep/README.md) | Summed fractional second/minute/hour/day delays. | Host signal parity is outside the supported profile. |

### Environment and execution

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [env](../commands/env/README.md) | Assignments split at the first `=`. With `-C`, relative programs are resolved in the child directory, including for missing-command status 127. Supports unset, debug diagnostics and split-string child launch. | Launcher permissions and supported split grammar. Changing argument zero or signal dispositions is unavailable. |
| [false](../commands/false/README.md) | Silent status 1. | Standalone metadata options exit 0. |
| [make](../commands/make/README.md) | Blank lines, comments and conditionals can separate a target from its recipes. `ifdef` expands the variable name and tests its stored value. Commas inside function references stay inside the `ifeq` or `ifneq` operand. Reads `--eval` before ordered makefiles and standard input. Supports `-C`, `-I`, `-e`, `origin`, directory messages, parallel jobs, recipe error handling, `-q` and old/new file assumptions. Includes tracing, variable and rule listings, undefined-variable warnings and `-L` symlink times. `-t` runs recursive and `+` lines and creates missing non-phony targets for skipped ordinary lines. Load limits and synchronized output require serial builds. Supports `.ONESHELL`, order-only prerequisites (`$\|`), global `override` and `private`, `info`, `warning`, `error`, text and filename functions, conditionals and iteration. | Include search uses the working directory and explicit paths. Automatic makefile rebuilding, the full GNU built-in database, `$(eval …)` and `$(file …)` remain unsupported. Inherited jobservers require a POSIX FIFO. |
| [printenv](../commands/printenv/README.md) | All or selected environment values; NUL output. | Launcher-visible environment only. |
| [sh](../commands/sh/README.md) | With `-c`, the first argument after the command becomes `$0`. A script file supplies its own `$0`. With `-s`, operands start at `$1`. Persistent sessions, expansions, pipelines, control flow and builtins. `-e` respects nested tests and AND/OR lists. `case` and pathnames support bracket classes. `test -ef` follows links on POSIX. | Windows rejects `-ef`. Partial shell grammar and descriptor/terminal/filesystem API boundaries. |
| [test](../commands/test/README.md) | String/integer/file predicates, repeated negation, Boolean forms and POSIX `-ef` identity comparison. | Windows `-ef` and unavailable terminal predicates reject. `-O`, `-G`, `-g`, `-k` and `-u` return false for missing files and reject existing files without metadata. |
| [timeout](../commands/timeout/README.md) | A zero duration disables the deadline. Positive fractions of a millisecond round up. Direct-child deadlines, status preservation, verbose signaling, TERM, HUP, INT, KILL and a grace interval. | Local build only. No descendant control. Windows rejects HUP and INT and terminates the child immediately at the deadline by default. A positive `-k` requests a bounded CTRL_BREAK attempt for TERM. |
| [true](../commands/true/README.md) | Silent status 0. | Standalone metadata options are handled separately. |
| [which](../commands/which/README.md) | Search stops at the first executable for each name unless `-a` requests every match. `-s` only checks for a match. Explicit paths bypass `PATH`. | No shell aliases, functions or builtins. |
| [xargs](../commands/xargs/README.md) | Each batch counts the program and fixed arguments toward `-s`. A child exit of 255 stops further launches and waits for active children. Argument batching, replacement, delimiters, confirmation and concurrency. `-a FILE` preserves child stdin, `-x` enforces batch size, and `--process-slot-var` assigns reusable child slots. `-i` and `-l` accept attached optional values. Conflicting grouping options follow GNU precedence and diagnostics. `-o` opens the controlling terminal per child. Windows children inherit the console for input. An unavailable terminal reports status 125 with the host error. | Host argument transport and process permissions. |
| [yes](../commands/yes/README.md) | Repeated output until interruption or output failure. `--` protects option-like operands. | No exact signal-status parity. |

### Network and serving

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [curl](../commands/curl/README.md) | HTTP/1.0 and HTTP/1.1 requests over HTTP(S), ordered protocol selection, URL ranges and lists, `--next` groups with shared global options, parallel downloads, `--fail-early` across serial and queued transfers, per-URL uploads and outputs, multipart forms, `-w` reporting, response headers in the body output or a separate dump, HTTP trailers, dot-segment handling, HTTP byte ranges and ranged local `file:` reads, variable expansion, JSON bodies, encoded query fields, per-status POST redirects, automatic Referer and HTTP error bodies. | HTTP/1.0 requires a known upload length. Raw `-G` data and local file paths accept UTF-8. Use `--data-urlencode` or `--url-query name@file` for arbitrary query octets. Other protocols, remote file authorities and non-Basic authentication need additional implementations. |
| [hub](../commands/hub/README.md) | MoonHub repositories, merge requests, issues, CI and account commands via the MoonHub 0.4.0 client. Shares its saved login. | Top-level help and version describe `cli/hub`. Subcommand help and diagnostics retain upstream `moonhub` names. API calls require access to a MoonHub server. |
| [serve](../commands/serve/README.md) | Static GET/HEAD including empty files, index files, MIME types, persistent connections and public directory handlers. | Trusted stable roots; no TLS/ranges/listing or race-free confinement. |
| [wget](../commands/wget/README.md) | HTTP/1.1 downloads, resource probes with HEAD and a 500/501 fallback, POST data, response headers, retry and resume, conditional downloads, directory layouts, backups and filtered HTML retrieval with duplicate URLs queued only once during recursion. | FTP, HSTS, WARC, full site mirroring and stdin authentication replay are unavailable. |

For a caller-owned Wasm HTTP listener, use the
[static files library](../commands/serve/static_files/README.md) in `cli/serve`.
Each directory handler validates its own root. Multiple handlers can share a
listener. Mounting a route preserves the prefix and query in directory redirects.

### Typesetting

| Command | Supported behavior | Limits |
| --- | --- | --- |
| [typst](../commands/typst/README.md) | Compilation/export, watch, eval/query, fonts, config and local templates with the MoonBit Typst 0.2.0 engine. Watch retries failed or missing image outputs on the next compilation. | Local packages, one thread and lexical paths. The Wasm driver lacks network downloads, self-update, an HTML server, `--pdf-creator` and `--source-map`. |

### Terminal and signal queries

| Command | Supported behavior |
| --- | --- |
| [clear](../commands/clear/README.md) | `-T` takes precedence over `TERM`. An unknown terminal type exits with status 1. `-V` prints the ncurses compatibility version, and `--version` prints the command package version. A `-V` immediately after `-T` is the terminal type. Unknown terminals and invalid operands use ncurses diagnostics. Reads the directory-format ncurses database selected by TERM, TERMINFO or TERMINFO_DIRS. Redirected stdout receives the same bytes. Padding-dependent commands are rejected. Windows requires an explicitly installed directory database. |
| [tput](../commands/tput/README.md) | With `-S`, a line longer than 8191 bytes is processed in separate chunks, following ncurses. Reads single or chained capabilities and `-S` batches. Supports ncurses numeric and standard string parameters, `-v` arity warnings, `-x clear` and `-V`. `dl` accepts a count and `dl1` deletes one line. A `-V` immediately after `-T` is the terminal type. Batch status counts absent capabilities and an unknown name stops execution. Positive `COLUMNS` or `LINES` override implicit dimensions. With redirected POSIX streams the database supplies dimensions, followed by the 80×24 fallback. Use `-T` for database dimensions. Live terminal size, initialization and padding require additional terminal support. |
| [tty](../commands/tty/README.md) | `-s`, `--silent` and `--quiet` suppress normal output. Unambiguous long options and GNU operand ordering are supported. Usage errors return status 2 and stdout write failures return status 3. A regular file, directory, pipe, socket or block device produces not a tty and status 1. Character devices require a terminal ioctl, and Windows descriptor queries require a public console API; these cases return status 2. |
| [kill](../commands/kill/README.md) | Linux maps the 31 standard signal names and numbers, with `-L` for a table. macOS supports HUP, INT and TERM. Arbitrary PID signal delivery and queueing require a host API. |

The standalone `test -t` reports false for redirected POSIX standard descriptors. `stty` and interactive `watch` require Wasm terminal attribute, resize and lifecycle APIs.

### System information

Use `--version` for the MoonBit command version. On its own, `-V` prints the
reference version for `hostname`, `ps`, `free` and `kill`. Both spellings print
the command version for `uptime`.

Linux `id`, `groups` and `whoami` resolve local names by decimal ID. Comment lines and records with invalid numeric fields are ignored. When IDs repeat, the first valid entry supplies the name. Missing or invalid process ID fields produce an error.

| Command | Supported host observations |
| --- | --- |
| [uname](../commands/uname/README.md) | Linux reads kernel fields from procfs. `-m` and `-a` use the host executable's ELF architecture on x86-64, AArch64 and RV64. `-p` and `-i` print `unknown` and are omitted from `-a`. macOS supports the Darwin kernel and operating-system names. Windows queries are unavailable. |
| [hostname](../commands/hostname/README.md) | Host names match without regard to case. Aliases and domains come from the first match. Address queries return distinct addresses in file order. Linux reads `/proc/sys/kernel/hostname`. `-s` prints the short name. Alias, domain, address and canonical-name queries use matching `/etc/hosts` entries only. `-y` reads the kernel domain name. Network interface discovery, DNS queries and name changes are unavailable. |
| [id](../commands/id/README.md) | Linux reads real and effective IDs and supplementary groups from procfs. The default report resolves local account names. It requires matching real and effective groups. `-a` is accepted for compatibility. `-Z` and `--context` reproduce the pinned build’s diagnostic for unavailable SELinux support. Named logins and decimal UIDs use the local account database. Supplementary groups that depend on external NSS providers are rejected. `-Gz` separates multiple users with double NULs. |
| [whoami](../commands/whoami/README.md) | `whoami` rejects extra operands and accepts unambiguous abbreviations of `--help` and `--version`. Reads process credentials from Linux procfs. Names must resolve from the first configured local files source in /etc/nsswitch.conf. External directory lookups and named operands are unsupported. |
| [groups](../commands/groups/README.md) | Use `--` before login names that start with a dash. Unambiguous long option abbreviations are accepted. Linux process groups and named login memberships from local account files. Named operands print `USER : GROUPS`. Unresolved external NSS names and supplementary memberships are reported. |
| [uptime](../commands/uptime/README.md) | On Linux `-p` reads elapsed time from `/proc/uptime`. `-s` reads boot time from `/proc/stat` and formats it in the active timezone. With neither flag the command exits with status 1 because load averages and logged-in user counts are unavailable. |
| [free](../commands/free/README.md) | Reads kernel-wide RAM and swap from `/proc/meminfo`. Supports binary and decimal units, human-readable output, one-line, low/high and commitment reports, and repeated samples. The raw counters refresh at most once per wall-clock second. Fractional waits use the public millisecond timer. `-V` prints the procps-ng reference version. |
| [ps](../commands/ps/README.md) | Linux reads process and thread records from procfs. Repeat `-o`, separate fields with commas or use `FIELD=` for an empty heading. `-q` keeps the requested PID order. `--sort` accepts signed field names. Names use local account files and command names use printable ASCII. Full and BSD formats show a subset of procps fields. Security labels and custom date columns are unavailable. |
| [nproc](../commands/nproc/README.md) | `--ignore` accepts a nonnegative decimal count with an optional leading `+`. The result is always at least one. The default follows the current process affinity, OpenMP thread settings and the CPU quota hierarchy on a standard cgroup v2 mount. Realtime scheduling policies ignore quotas. `--all` counts configured CPU directories from sysfs. Nonstandard cgroup v2 mounts are rejected. |

## Shared boundaries

- **Text and numbers.** The first nonempty `LC_ALL`, `LC_CTYPE` or `LANG`
  controls character decoding. `cut -c`, `rev` and `wc -m` recognize UTF-8
  codesets such as `C.utf8` and `zh_CN.UTF-8`. Width calculations in `wc`,
  `fold`, `expand`, `unexpand` and `column` use Unicode 16.0 widths with
  narrow ambiguous characters in those locales. Grep uses the same locale
  precedence and Unicode 18.0 character properties. `sort`, `comm` and `join`
  use byte collation in C and C.UTF-8. Regional language collations require
  additional locale data. The Unicode regex profile in `rg` and JSON string
  handling in `jq` are separate.
  Numeric tools with extended-precision formatting use the documented fixed
  Linux amd64 profile. `seq` rounds the index, product and sum separately.
  The shared numeric parser combines the exponent with the position of the
  decimal or hexadecimal point before checking the range. Individual commands
  retain their input length and precision limits.
- **Filesystem.** `x/fs` offers optional file identity on POSIX and NTFS.
  Some operations need unavailable metadata or APIs for Windows volume types,
  permission bits, ownership, handle truncation, umask or timestamps.
  POSIX links and Windows junctions differ. On macOS, reading a directory's
  own size can fail even when its children can be listed.
- **I/O and effects.** Earlier output and successful mutations can remain after
  a later failure during decoding, transfers or multi-operand commands. Failed
  writes are never replayed. Where a write's effect is uncertain, reported
  committed bytes are a lower bound.
- **Memory.** Base32 decoding, `diff`, regex `tac` and multiline `rg` can
  retain complete inputs. `jq --slurp` collects values. Records, captures
  and scripts can also grow. External sorting and some splitting and layout
  modes need temporary storage.
- **Runtime.** Launcher policy controls filesystem, network, environment and
  child-process access. Automatic terminal detection and signal handling
  vary by host. Use explicit output options to avoid terminal inference.

See the decisions for [streams and resources](adr/0003-streams.md),
[filesystem](adr/0004-filesystem.md), [HTTP transfers](adr/0005-transfer.md),
[processes](adr/0006-process.md), [languages](adr/0007-language.md) and
[data formats](adr/0008-data.md). The [performance guide](performance/README.md)
explains the algorithms and their resource costs.

### Filesystem and cleanup

`cli/core/dir` keeps the directory-only `rmdir` operation from
`moonbitlang/async` 0.22.11. Generic removal also accepts regular files.
File-only removal protects directories during `rm` of a non-directory operand,
`unlink`, link replacement, sort run disposal and cleanup of incomplete
downloads, split outputs and archives.
For `rm -i`, a directory that replaces the prompted file survives confirmation.
Another file at the same name can still be removed.

Filesystem commands append child names to the supplied directory without collapsing `..`. On POSIX a preceding symbolic link determines which parent is reached. New `tee`, `curl` and `wget` data files request mode `0666` before the process umask is applied. Existing files keep their mode.

Multi-source `mv` protects files already moved into the target directory, including from simple backup replacement. Numbered backups permit repeated names. Simple backups cannot replace the source itself. Local `curl` transfers reject a destination that resolves to the source file. `tar --index-file` rejects collisions with the archive, file lists and selected source files. Checks follow hard links and symbolic aliases for file writes. Redirected input identity is available on Linux with procfs and macOS. The checks assume stable directory entries during the operation.

Temporary directory cleanup checks the original identity without following
the final link. Where identity is unavailable it can only check the entry
type. Callers must control the parent during cleanup. A failed close can be
retried after restoring the original directory.

Linux `cp`, `du`, `find`, `stat`, `tar` and `tree` use decimal mount IDs from procfs to obtain device numbers. A cache miss reads the current mount table once. A failed read or malformed record reports an error without mixing device numbers and root types from different reads.

Filename patterns in `diff`, `du`, `find`, `grep`, `ls`, `tar` and `wget` honor backslash escapes inside bracket expressions. For example, `[a\-z]` selects the three characters `a`, `-` and `z`, while `[a-z]` selects a range. This applies when wildcard matching is enabled.

### Text input and matching

On Linux and macOS, `wc` sizes multiple count columns using the byte length of a regular file redirected to stdin.

`grep` accepts repeated use of the same matcher flag. Combining distinct flags from `-G`, `-E`, `-F` and `-P` exits with status 2.

For regular-file stdin, `grep -m` reads trailing context through positioned reads on Linux and macOS. The shared input remains at the end of the last selected record. Linux uses procfs to obtain the initial offset. On macOS start at byte zero. A detected mismatch returns status 2, but repeated identical records can hide a nonzero starting offset. Repeated `-` operands within the same invocation retain their position. Windows has no equivalent inherited descriptor view in the current Wasm host.

In the workspace, `expand` and `unexpand` share [tab-stop lookup](performance/streams.md#display-columns-and-quoting) and overflow diagnostics. Both select the first stop strictly beyond the current column, including after a backspace. A trailing `/N` aligns to multiples of N, while `+N` counts from the last explicit stop.

### Time zones

On Linux, a missing `/etc/localtime` with unset `TZ` selects UTC. Named zone
files take precedence. For an inline daylight timezone without dates, a host
with no `posixrules` file uses the GNU fallback transitions in March and
November. An installed custom `posixrules` table used without a matching named
zone requires explicit transition dates.

## Find expressions

### Traversal and selection

`-prune` stops descent even when its result is negated. `-P` visits links physically, `-H` follows starting-point links, and `-L` and `-follow` follow directory links while detecting ancestor cycles. `%y` and `%Y` report entry and target types.

`-printf` and `-fprintf` render access, status-change and modification times with GNU fractional seconds and C-locale calendar fields. For unavailable birth times `%B@` prints `-1.-000000010` and other `%B` fields are empty. `%l` is empty on non-links and diagnoses unavailable stored link text on symbolic links.

Descendant paths use `/` on every platform. `-regex` and `-iregex` match the whole displayed path in the C-byte or UTF-8 profile. `-regextype` accepts all 13 GNU findutils 4.10.0 syntax names from its position onward. Supports case-insensitive name and path matching, comma-separated file types for `-type` and `-xtype`, hard-link identity with `-samefile`, size, time and access predicates, `-files0-from`, named output (`-fprint`, `-fprint0`, `-fprintf`), comma-separated expressions, `-quit` and batched `-exec`.

`-execdir` runs in the containing directory and groups consecutive siblings with `{} +`. `-ok` and `-okdir` prompt per match and isolate child standard input. Both directory actions reset `-ignore_readdir_race`. `-ignore_readdir_race` suppresses missing entries at deferred stat or deletion.

`-noignore_readdir_race` restores diagnostics. `-warn` and `-nowarn` control positional diagnostics. Leading `-O0` through `-O65535` select GNU expression ordering. At level 2 or higher, pure comma operands of different costs can switch places and change the result.

A path glob ending in `/` warns when it matches no command-line starting point, except under `POSIXLY_CORRECT`. `-newerXt` for `X=a,c,m` compares against signed epoch seconds, ISO and slash dates, English month names, clock times and compound relative intervals from seconds through years.

Zone abbreviations use fixed offsets. GNU free-form phrases, locally ambiguous abbreviations and repeated local clock hours have limited support. `-daystart` anchors subsequent day and minute age predicates to the local day, using the UTC offset at startup.

Under `-L`, a non-directory component in a child link target produces one error per visit. Name tests can proceed and the first type or metadata test retries the lookup. Missing roots and directory read errors still fail.

### Diagnostics and host limits

`-D` supports `tree`, `opt`, `rates`, `search`, `stat`, `time`, `exec`, `all` and `help`. Expression traces reflect the MoonX plan. Nested groups can differ in intermediate dump order and operator spelling. A failed spawn has no PID to report.

MoonX needs `-warn` to enable interactive-style warnings. Directory actions use path-based working directories and reject `{}` in the program name as in GNU 4.11.0. Windows requires an absolute program path. `-ok` and `-okdir` accept the C-locale `y`/`Y` response.

MoonX gives the child an empty null device. GNU findutils 4.10.0 closes file descriptor 0. Named root lists can be compared with standard input on Linux and macOS. List paths must be valid UTF-8. Record errors always identify the input list, including after a missing starting path.

`-samefile` requires comparable file identities (NTFS on Windows). The pinned GNU build and MoonX profile have no SELinux labels. `-context PATTERN` fails during parsing. `%Z` in a formatted action emits an empty field, reports the entry and sets exit status 1.

Linux with procfs supports `-xdev`/`-mount`, `-fstype`, `-inum` and `%D`, `%F`, `%i` on readable files and directories. Physical links and special files have no accessible inode and use their parent for mount data, which can differ for individually mounted files.

Failed inode and mount queries skip the remaining expression for that entry and set status 1. Owner, group, mode and link count queries need additional metadata. `-lname` and `-ilname` handle non-links, empty patterns and `*`. A link requiring stored target text triggers an error and skips further actions on that entry.

`-ls` and `-fls` require the missing ownership and mode fields.

## Tree rules and metadata

`tree -h` displays sizes in human-readable units. On macOS the Wasm host
cannot supply directory sizes. For a directory listing, omit `-s`, `-h`,
`--si`, `--du` and `--sort=size`. A failed size query identifies the affected
path without exposing the filesystem API.

`--gitignore` follows tree 2.2.1 pattern rules. A matching `!` exception in
any active file keeps an entry even if another rule excludes it. Directory
rules apply only to their subtree. `--info` reads tab-prefixed descriptions
from `.info` and uses the nearest matching group. Explicit rule files must
be readable. Optional files include `$GIT_DIR/info/exclude` and
`/usr/share/finfo/global_info`. Rules and input lists use UTF-8. Listed
names never trigger filesystem lookups. They have size and timestamp zero,
and `--fflinks` reads link targets from the list.

Filesystem sorting uses byte order and whole seconds. `-D` and `--timefmt`
use the shared time zone and format directives with English names. Some
platform-specific strftime modifiers are unsupported. `--hyperlink` emits
OSC 8 links in text output. The default host comes from Linux procfs or
falls back to `localhost`. Use `--authority=.` for a hostless URL.
Each `-x` operand sets its own device boundary. Tree prints a crossing
directory without descending. JSON and XML show zero for root device and
inode fields. Listed names have zero for both fields. Text and HTML use the
physical operand. Reading an inode requires a readable regular file or
directory. Physical links and special files use the parent mount for device
numbers. In JSON and XML a nested link uses its target's numbers, or zero
when the target cannot be resolved. `-F` marks symbolic link operands with
`@` and checks executable files using the current user's access, which can
differ from testing all execute bits. `-l` follows nested directory links and stops at repeated ancestors. `-p`, `-u`, `-g` and `-R` with `-L` are unavailable. Explicit directory links list their
contents. Reading stored link targets and selecting colors by mode still
require more host metadata.

## Tar archive limits

Uncompressed `tar -t` reads files and stdin sequentially. It skips member
payloads and padding while checking for truncation. Headers and extension
data share a 64 MiB limit. Gzip listings and other operations limit the
archive and combined payload to 64 MiB each. Tar accepts up to 65,535 members.
Create a new archive or explicitly select an edit operation.
Disk extraction accepts regular files and directories and refuses existing
files by default. Use a destination tree you control.

If input collection fails during append or update, the existing archive and
`--index-file` contents remain unchanged. The [archive edit tests](../commands/tar/internal/driver/edit_wbtest.mbt)
cover a missing operand after a valid one.

The default format is GNU. GNU and oldgnu use long-name and long-link
records. `-H ustar` splits paths between the prefix and name fields.
V7 accepts names under 100 UTF-8 bytes and omits owner names. `--posix`,
`-H posix` and `-H pax` create PAX archives. Reading resolves extended
paths, link targets, sizes, owners and modification times before selection.
Disk extraction validates the resulting paths. Sparse members, multi-volume
data and base-256 numeric fields are unsupported. Gzip is the only compression
codec. Archive names are always local and records are buffered.

### Member selection and directory changes

The workspace `tar` command supports numbered occurrences, starting members
and names supplied in archive order. Each name follows the recursion setting
in effect at its position. Listing and stdout extraction can finish at the
requested occurrence. `-xO` writes regular file payloads. Filesystem
extraction validates the archive before writing.

Creation preserves filesystem enumeration order by default. `--sort=name`
orders each sibling group by unsigned UTF-8 bytes, including supplementary
characters. Operands and existing archive listings retain their input order.
`--sort=inode` requires numeric directory-entry inode values when a directory
has multiple children.

During creation, each `-C` changes the source directory for the operands that follow it. Relative directory changes accumulate. Tar preserves each member’s argument spelling, writes the archive in the invocation directory and resolves `-X` and index files there. If a later directory change fails, earlier full archive records and verbose output follow GNU’s buffering rules.

During listing and extraction, tar opens the directory associated with a matching operand before applying occurrence and exclusion filters. It can extract earlier members before opening a later destination, including a directory the archive itself created. An unused directory attached to an unmatched name normally stays unopened. With `--same-order`, tar also processes pending directory arguments when reporting missing names.

Reading a directory operand accepts GNU backslash escapes. On Windows, drive-qualified absolute paths, UNC paths and paths beginning with `.\` or `..\` preserve native separators and drive roots. Other relative names follow GNU unquoting. A decoded non-UTF-8 directory name requires a byte-path filesystem API when tar opens it.

On Windows, tar directory changes and the tar and du exclusion-file readers distinguish missing paths from regular-file parents. They check the parent after a failed lookup to select the corresponding GNU diagnostic.

### Quoting, exclusions and file lists

All ten GNU file name quoting styles apply to listings, verbose link targets,
index files and member diagnostics. Character additions and removals take
effect in argument order. In UTF-8 locales the two locale styles use
typographic quotation marks. Literal output preserves the original bytes
of missing member operands.

Exclusions match patterns at any path component. `--exclude-vcs` omits
version-control files and directories, and `--exclude-backups` uses GNU tar’s
three editor backup patterns. Creation skips excluded directories before
opening them. Reading checks each stored member separately.

During creation, `--exclude-caches` checks the 43-byte signature at the start of `CACHEDIR.TAG`. `--exclude-tag=FILE` recognizes a readable marker by name. Both keep the directory and the marker. Their `-under` and `-all` variants keep only the directory or omit it entirely. The last matching rule in effect for an operand wins. Explicit operands below a tagged directory can still be archived. Listing and extraction accept these options without consulting the host directory tree.

Tar accepts repeated `-X` and `--exclude-from` pattern files, including standard input. Each line retains leading whitespace and loses trailing whitespace. A fatal pattern file error during creation leaves any archive records already flushed. In archive-order selection, earlier requested members can be listed before a later pattern file error.

Tar accepts `-T` and `--files-from` in create, list and extract modes. A list can name files, supply positional selection options or include another list. Each list uses the separator and verbatim setting in effect when it opens. `--null` selects NUL-separated literal names. `--no-null` restores newline and option processing. A newline list that encounters a NUL issues a warning and switches delimiters. Opening non-UTF-8 filesystem paths requires a byte-path API.

With `-s`, an earlier extracted regular file can supply a subsequent `-T` member list or `-X` exclusion list. Extraction validates the selected paths before writing. Tar buffers the selection from standard input, so a producer must be able to finish the list before receiving archive output.

### Input streams and listings

The command detects gzip compression in named input archives. A gzip stream
read with `-f -` requires `-z`. An empty plain input reports an invalid archive.

Tar records wildcard, anchoring, case and slash settings when each member name
or exclusion appears. By default, an ordinary member name matches literally
from the start of the path. Explicit wildcard selection accepts `*`, `?` and
bracket expressions. The C locale counts UTF-8 bytes and UTF-8 locales count
characters.

`-R` counts 512-byte blocks in the uncompressed archive. Listing and verbose
creation report the header block. Verbose extraction reports the block
immediately after the header. `--utc` enables detailed listings even without
`-v`. `--show-omitted-dirs` reports each directory skipped during listing or
extraction.

Creation accepts ordinary operands and `--add-file=NAME` in command-line order.
The current `--unquote` setting controls octal and C escapes in each name.
Archives retain relative path spelling, including `./`. By default a missing
input produces a diagnostic and exit 2 after readable inputs have been
archived. File creation needs a UTF-8 host path. The command can match decoded
bytes against member names without opening a host path.

### Header fields, transforms and extraction

PAX creation stores extended names and fractional modification times as
needed. It omits access and change times. `--pax-option` supports comma-separated
`delete=PATTERN` filters and `exthdr.name` templates with `%d`, `%f` and `%%`.
`globexthdr.name` accepts `%%` and `%n` (1 for the single global header).
Deleting a path field leaves only the fixed-width fallback. Other keyword
assignments are rejected. Single-volume labels use GNU volume headers
(up to 99 bytes) or the global PAX field `GNU.volume.label`. `--test-label`
checks the leading header. A failed `-V` check prevents extraction.

`--transform` and `--xform` use byte-oriented basic regular expressions
by default. Substitutions support `x` for extended expressions, `i`, `g`,
a match number, captures and ASCII case conversion. An empty match directly
after a nonempty match does not count as another occurrence. The default scope
includes member names (`r`), symbolic link targets (`s`) and hard link
targets (`h`). Use `flags=` to set the scope or uppercase flags to disable
individual targets. Results must be valid UTF-8.

Reading selects stored names before substitution. Tar removes leading
slashes and prefixes through the last `..` component from rewritten paths,
then applies `--strip-components` and `--one-top-level[=DIR]`. Omit DIR
only for a recognized archive suffix. Disk extraction rejects unsafe or
conflicting destinations and unsupported member types before writing.

Tar and unzip protect the input archive during replacement, including hard links when file identity is available. They stream backups to an unoccupied name, independently of the archive size limit. A failed or cancelled new write removes the incomplete file. Files already completed and directories already created remain in place. The caller must control the destination tree.

During creation, `--exclude-ignore` and `--exclude-ignore-recursive` read
patterns from each visited directory. Rules apply within the current input
tree. Explicitly named `.cvsignore` rules apply only to immediate children.
`--exclude-vcs-ignores` reads Git globs, whitespace-separated CVS patterns,
Mercurial glob and regexp rules, and Bazaar globs and `RE:` rules. These use
tar's matching conventions. Git negation and directory-only syntax do not
have their full Git semantics.

Creation uses fixed initial modes (0644 and 0755), IDs and time (zero).
`--mode` adjusts those modes. `--owner` and `--group` accept decimal IDs and
`NAME:ID`. A name alone keeps ID zero. ID zero defaults to `root` when set
explicitly. Other numeric IDs have no automatic name lookup. Fields allow
31 bytes per name and IDs up to 2,097,151. `--mtime` accepts nonnegative
`@SECONDS`, ISO dates and date-times in local time or with `Z` or ` UTC`.
The seconds field accepts values through 8,589,934,591. Only PAX preserves
fractions, up to nine decimal places. Relative dates and
GNU date expressions outside this subset are rejected.

`-r`, `-u`, `-A` and `--delete` stage a replacement after checking the uncompressed records and trailing padding. Updates compare whole-second modification times. `-N` checks both modification and status-change times. `-h` follows links to regular files. `--one-file-system` relies on Linux mount IDs. `-d` compares file bytes and directory kinds. `-W` verifies the written bytes. Totals and checkpoints report buffered I/O without transfer rates.

Extraction uses host creation permissions and times by default. `--overwrite`, `-U` and `--keep-newer-files` support regular files. `--backup` requires a new backup name. `-p` applies stored regular-file permission bits. Extraction never restores
ownership, ACLs, extended attributes or SELinux labels. `--ignore-failed-read`
applies to missing input paths and non-directory parents. List-file errors,
unsafe paths and payload read errors remain fatal. `--warning` controls
`cachedir`, `filename-with-nuls`, `failed-read` and `existing-file` diagnostics.

## ZIP creation limits

Use portable relative paths for new archives. Input data, the converted
payload and the archive each have a 64 MiB limit. An archive can hold up to
65,535 entries. Ordinary creation refuses existing destinations and links.
Use `-sf` to preview a selection, including `-d` and `-U` operations.

`zip -v` reports actual compressed sizes. MoonBit Deflate can choose a
different encoding than zlib, so sizes and percentages can differ even
when the decoded bytes match. `-db` and `-du` count original input bytes.
With `-fd` and line conversion the local header uses the converted size to
agree with the data descriptor. The writer omits Unix ownership and mode
metadata. BZip2 creation is unavailable.

`-l` and `-ll` check the entire input for binary controls. Info-ZIP makes
the conversion decision from the first buffer. Comments use 256-byte input
chunks. A leading empty archive comment line is preserved. The pinned
Ubuntu build aborts on that input. Combining filename input via `-@` with
comment prompts exits 9. `-lf FILE` creates an entry log and `-la` appends. `-R` recurses from the working directory. `-nw` treats stars and brackets literally while `?` still matches one byte. With `-ws`, `*` and `?` stop at `/`, `**` can cross directories, and a character class can explicitly match `/`.

`-d` and `-U` select existing entries. `-u`, `-f`, `-g` and `-DF` compare or merge input files using DOS timestamps. Edits keep unchanged records and stage the complete archive before replacement. Split volumes, encryption, repair and source deletion are unavailable.

## ZIP extraction

Use `-Z` first for ZipInfo listings. Listings read the central directory.
Quote member patterns so the shell leaves them intact. `*` and `?` can cross
`/`. Use `-x` after the archive to exclude names and `-C` to ignore ASCII case.

Disk extraction checks paths and selected checksums before creating files.
Use a stable directory you control. Existing files are refused by default.
`-n` skips them, `-o` replaces regular files and `-B` saves a backup under a
new name. `-u` extracts new and newer files. `-f` only updates existing files.
Backups stream independently of the 64 MiB limit on the archive and the
combined selected payload. The entry limit is 65,535.

`-p` writes selected data as it decodes. A late error can leave a prefix on
standard output. If any requested pattern is missing, matching data still
prints and the status is `11`. `-c` adds member headings. `-a` converts members
marked as text and `-aa` converts all members, mapping CRLF and CR to LF and
removing Ctrl-Z.

Unzip update comparisons use stored Unix or DOS times. Ownership, special bits and timestamp restoration are unavailable. `-Zv` uses the long listing, and `-I` and `-O` accept UTF-8 only.

## Awk limits

Compatibility and lint modes check selected GNU extensions and file hooks. `-o` writes validated source. `-p` reports evaluator steps. Interactive debugging, native library loading, arbitrary precision and GNU instruction profiles are unavailable.

Both `-` and `/dev/stdin` select standard input with the streaming and pull readers.
Ordinary LF records stream. CSV, custom record separators and main or dynamic
`getline` can buffer standard input. With `-E` in these modes, write `./x=7`
to address a file named `x=7`. Bare assignment-shaped names are rejected.
Byte mode preserves record bytes and uses UTF-8 file names.

`-S` restricts named inputs at open time. GNU checks new names during
`ARGV` mutation. The interpreter handles `>` with `-` or `/dev/stdout` directly,
so those redirects still print. File redirection is blocked. Diagnostics can
omit the exact instruction and record location. Process pipes and `system()`
are unavailable in both modes.

With default `FS`, `a \r\n` has one field here and two in GNU Awk with
`LC_ALL=C`. Printing an unset array element twice yields two empty lines.
The pinned Linux build of GNU Awk prints an empty line followed by `0`.

<a id="rg-candidate"></a>

## rg profile

The current rg implementation provides Unicode regex search, ignore/glob/type
selection, encoding conversion, preprocessing and structured output.
Default decoding recognizes UTF-16 byte order marks. `-E none` preserves the input bytes.
Linux and macOS read a redirected regular file, pipe or socket by default and otherwise search the current directory. Windows requires a path or `-` for stdin. `-z` searches `.gz` and `.tgz` files, including concatenated gzip members. Other compressed formats, PCRE2,
one-filesystem and byte-based DFA cache-limit requests reject. Compatibility
flags for threads and mmap do not enable parallel search or memory mapping.
Preprocessors require permission to launch children; multiline search can
retain the complete input.

Automatic color, hyperlinks, headings and line numbers are not inferred from
terminal state. Select supported explicit modes. The
[command README](../commands/rg/README.md) and
[runtime notes](../commands/rg/internal/sys/README.mbt.md) describe usage and
host-specific boundaries.

## Diff output

With `diff --no-dereference`, a symbolic link and a regular file produce a type difference even when the link points to that file. Dangling links participate in directory comparisons. Comparing two distinct links requires their stored target text and reports an explicit capability error with status 2 on MoonX. An alias of the same directory entry can be reported identical.

GNU diff pagination uses 66-line pages with a date, comparison title and page number. Each file pair starts a new sequence and honors embedded form feeds. Directory, binary and identical-file messages appear after paginated patches. MoonX renders the pages directly.

GNU diff’s `--color=always` and `--palette` select byte sequences for normal, context, unified and side-by-side output. Scripts and merged text preserve their file contents. Automatic color stays off on MoonX until the runtime can identify terminal stdout. Redirected automatic output matches GNU diff.

GNU `ls` and `diff` both preserve the literal question mark after the DEL byte in a `^?` palette escape. The `\?` escape produces the DEL byte alone.

GNU diff accepts `-L LABEL`, `-LLABEL` and `--label=LABEL` for the old and new file labels. Labels replace the filename and timestamp in context or unified headers. A third label reports an error.

GNU diff and the workspace use `--speed-large-files` to select long runs of matching lines during expensive comparisons. The default search also limits the cost of finding a split. `--minimal` disables both shortcuts, including when combined with `--speed-large-files`.

GNU diff’s `-D` and custom line and group formats merge file inputs. They support old and new line numbers, widths and precisions, decimal, octal and hexadecimal values, byte literals and conditional text. `%L` preserves an incomplete final line. The default line format adds a newline. Comparing two different directories in this mode reports exit status 2.

GNU diff and the workspace select function headings from the original left file before the hunk’s leading context. `-p` selects context output when no format was given. `-F RE` supplies a basic regular expression for context or unified headers and can be repeated. The 40-byte excerpt preserves source bytes even at a multibyte boundary.

GNU diff and the workspace apply `-I` to whole groups of changed lines. Matched changes can still appear inside the context of a nearby visible change. Repeated expressions form a single GNU basic regular expression, with byte matching in C and character matching in UTF-8 locales.

GNU diff side-by-side output honors the total width, tab stops and character display widths in the C and UTF-8 profiles. The gutter distinguishes insertions, deletions, replacements and unequal final newlines. Common-line filtering and case or whitespace comparison preserve the input bytes displayed on each side.

GNU diff and the workspace support case-insensitive directory entry and basename matching, including recursive comparisons, exclusions and `-S`. The C locale folds ASCII letters. The UTF-8 profile compares Unicode simple lowercase values and retains the spelling from each operand. In a fixed-operand batch, GNU diffutils 3.12 closes a directory lookup descriptor after scanning for a case-insensitive basename. Later operands using that descriptor report a bad file descriptor.

## HTTP transfers

For a resumed 206 response, `curl` and `wget` match the `bytes` unit without regard to letter case. Positions and any explicit total must contain only decimal digits. Both commands check the start offset and advertised span before appending. Each command decides how to handle an incomplete transfer and when to commit file output.

An empty decoder input leaves a completed gzip member intact. Rate-limited reads observe the deadline even when no delay is due. An error from a chunk framing or trailer callback propagates as a failure even when the callback reports an unexpected EOF.

Both clients can select an IP family, load a PEM trust file and limit the download rate. HTTP response bodies stay encoded unless decoding is requested. Curl `--compressed` accepts gzip and zlib-wrapped deflate. `--raw` preserves encoded bytes, chunk sizes, separators and trailers. Wget `--compression=auto` requests gzip for full downloads. Explicit gzip conflicts with `--continue` and `--start-pos`. HTTP lengths and ranges count encoded bytes.

The `restricted_option_specs` tables in the [curl](../commands/curl/options.json) and [wget](../commands/wget/options.json) declarations list unsupported selections. They include HTTP/2 and HTTP/3, non-HTTP network protocols, advanced TLS controls, authentication beyond Basic and WARC recording. Selecting an unavailable feature returns an option error. See the [transfer ADR](adr/0005-transfer.md) for transport limits.

### Curl

Curl applies `--output-dir` to named downloads, including names selected by `Content-Disposition`. `--create-dirs` creates missing output and header-dump directories with POSIX mode `0750` before umask. The header dump uses its own supplied path. `--skip-existing` follows local symlinks and skips existing files and directories before sending a request. With `-OJ`, the pre-transfer check uses the name derived from the URL.

Curl 8.22.0 and the workspace both try `FILE.1` through `FILE.99` when `--no-clobber` encounters an existing output. Concurrent transfers reserve each filename exclusively. Retries and `--remove-on-error` use the selected path. `--clobber` also permits overwriting a server-selected filename.

Curl accepts bytes or decimal fractions of binary units K through P with `--max-filesize` and `--expand-max-filesize`. A zero size disables the limit. An advertised HTTP length above the limit returns 63 before body output. An oversized chunked, close-delimited or local transfer writes the permitted prefix and returns 63. Header output is independent of the body limit. `--ignore-content-length` also accepts malformed and conflicting length fields and keeps their original bytes in the header dump.

Curl accepts `--etag-compare` and `--etag-save` and their `--expand-` forms for a single URL. Comparison strips CR, LF and NUL bytes, then adds the condition after explicit request headers. Saving records nonempty ETags in 2xx and 3xx response headers and trailers as they arrive. A directory destination skips the transfer before any response or body is written and yields status 26. A shorter replacement in a regular file exits with status 23 and preserves its contents because the released filesystem API cannot shorten an open handle.

Curl reads UTF-8 URL lists from `--url @FILE`, a positional `@FILE` or `@-` on stdin. Listed URLs occupy ordinary transfer positions and select remote filenames by default. Errors while reading a list return status 26. Each line, including a terminating LF, can contain at most 8,091 bytes.

Curl expands URL lists and ranges into numbered output captures. `--next` requires a preceding URL and starts a fresh request group. `%{urlnum}` spans groups and `%{redirect_url}` resolves relative locations. Each `--proto` or `--proto-redir` list must leave a protocol enabled. The last list applies. Parallel transfers share global and per-host limits. Transfers using a shared cookie jar, header dump, ETag file or stdin upload run in order. `-C -` uses the local output size. An explicit offset selects the first source byte to append. An HTTP 200 with that exact `Content-Length` completes the transfer without appending bytes. Other full responses to a positive resume request fail with status 33. Multipart form parts are buffered. Write-out fields and JSON cover a subset of upstream metrics.

Curl variables use case-sensitive ASCII names of 1 through 127 bytes. Byte ranges on files and inline values include both endpoints. Importing an existing environment variable uses its entire value. The `--expand-*` options accept colon-separated functions, preserve arbitrary non-NUL bytes in request bodies and variable assignments, and limit an expanded value to 9,999,999 bytes. Missing variable files produce curl exit 26. Text-valued URL and filename arguments require UTF-8.

### Wget

Wget resumes a named `-O` output with `-c`. `--start-pos` takes precedence and positive offsets suppress saved headers. `-O` disables timestamp checks. The combinations `-N -nc`, `-q -v` and `--method` with POST shortcuts exit 1. `-E` assumes HTML when the server omits the media type. Filename restrictions use `lowercase` and `uppercase`. The `windows` and `vms` filename modes use `@` before a query. With ASCII input, `--no-iri` preserves unreserved percent escapes in the HTTP request target.

Wget takes the decimal prefix of the first `Content-Length` field. `--ignore-length` reads to the final chunk or connection close. `--content-on-error` saves HTTP error bodies and retains exit 8. Exhausting explicitly requested HTTP status retries returns 4. Authentication failures discard the body and exit 6. HTTP 204 skips opening a destination, and a conditional 304 preserves the local file.

Wget follows ordinary HTML links and embedded resources with depth, host, path, tag, glob and POSIX regex filters. Directory prefixes, host directories, path stripping and response-based extensions select local names. `--mirror` combines unlimited traversal and conditional requests. `-k` converts links in UTF-8 HTML after local names are known. `-K` saves the original page with a `.orig` suffix. This profile omits robots.txt, CSS discovery and restoration of server modification times. Use recursion only where permitted.

## Checksum lists

`cksum -a crc32b` computes the IEEE CRC-32 of the input bytes. The default
`cksum` uses the POSIX CRC and folds in the byte count. With `--debug`, the
default CRC reports its lookup table once after the first input opens. IEEE
CRC-32 reports its slicing-by-8 implementation for each opened input.
Checking a manifest or computing another digest emits no backend message.

Checksum manifests use UTF-8 filenames. Invalid UTF-8 counts as a malformed
record. With `--strict` any malformed record fails verification. Otherwise a
valid match is still required, and read errors or mismatches still fail.
The first untagged record determines how leading spaces and asterisks in
filenames are interpreted across the input manifests. With an explicit
algorithm, `cksum` retains the width of a fixed digest tag for subsequent
untagged records. Base64 checks compare the canonical padded text.

## Gzip streams

Gzip, gunzip and zcat start each member with an empty DEFLATE history. They
check the optional header CRC and each member's IEEE CRC-32 and uncompressed size, including in
`-t` mode. A trailer error can follow bytes already written to stdout. In output mode gzip stops after a corrupt trailer. In test mode it reports bad trailers in later operands. Gzip
format diagnostics give the command, operand and cause, such as
`gzip: bad.gz: invalid compressed data--crc error`.

Gzip, gunzip and zcat validate the complete stream for `--list`. The size columns include all members. A verbose listing uses the last CRC-32 and the input file's modification time. `-N` selects the first member's stored basename and the last nonzero stored timestamp. Multiple file operands can produce totals. Names are emitted as bytes. On Windows a verbose stdin listing uses a stored time when selected, or the last available time, initially the Unix epoch. Set `TZ` when a local timezone database is unavailable.

All three commands accept GNU gzip’s `-L` and `--license` action. It prints the GNU gzip 1.14 notice and exits at that position. Invalid options and suffixes encountered earlier retain their diagnostics. The MoonBit command modules use Apache-2.0.

With `-f`, stream decompression copies plain bytes, including bytes after the final gzip member. Integrity tests accept plain input and listings still require compressed input. A second `-f` permits decoding past reserved gzip flags and header checksum errors while retaining exit status 1. The decoder recognizes unsupported ZIP, pack, Unix compress and LZH input signatures before raw copying. Named-file replacement still requires filesystem metadata preservation.

Gzip, gunzip and zcat support `--synchronous` for streams on Linux and macOS. A redirected regular file is synchronized before exit. Windows has no public file synchronization operation for the inherited standard output handle, so data processing with this option exits with status 2 before writing.

`gzip --rsyncable` produces a standard gzip member with byte-aligned, content-dependent DEFLATE blocks. Localized edits can leave long runs of compressed bytes intact. The MoonBit and GNU encoders can choose different block ends and compressed representations. Gunzip and zcat accept the option during decompression.

The `GZIP` environment variable supplies default compression levels, `--rsyncable` and `--synchronous` to all three commands. Spaces and tabs delimit its words. Other options and operands are ignored, including their option arguments. Command-line levels take precedence. The legacy `-b BITS` and `--bits=BITS` accept decimal digits. Gzip members continue to use DEFLATE.

On POSIX, `-a` and `--ascii` process binary data and warn unless quiet mode is active. On Windows, text compression maps CRLF to LF, preserves a lone CR and ends at Ctrl-Z. Text decompression expands each LF to CRLF after decoding. Checksums and sizes describe the uncompressed bytes in the gzip member. [Microsoft CRT text-mode translation](https://learn.microsoft.com/en-us/cpp/c-runtime-library/file-translation-constants?view=msvc-170)

With `--keep`, verbose output for a named input streamed to stdout says `created stdout`. Creating a sibling file with `gzip -k FILE` or `gunzip -k FILE.gz` requires copying permissions, ownership and timestamps. Both commands report that limitation before creating the destination.

## Windows byte streams

For untagged checksum records, the Windows default marker is `*`. POSIX uses
a space. Explicit `-b` and `-t` select the marker on both platforms. All
three modes hash the original bytes, including CRLF, invalid UTF-8 and data
after Ctrl-Z. MSYS2 GNU coreutils 9.0 produced these records for named files,
redirected file handles and pipes on Windows Server 2025.

On the same three Windows inputs, MSYS2 GNU `cat` 9.0 copied all bytes by
default. With `-E`, it displayed CRLF as `^M$` plus LF and bare LF as `$`
plus LF. A lone CR, NUL, invalid byte and Ctrl-Z followed by data survived.
MSYS2 GNU `grep` 3.12 with `-a` preserved the selected lines byte for byte.
On a NUL-containing file, `--binary-files=without-match` returned 1 and
`--binary-files=binary -q` found a match after Ctrl-Z and returned 0. Both
binary-policy checks left stdout and stderr empty. The Wasm commands matched
these outputs and statuses for files, redirected handles and pipes.

MSYS2 GNU diffutils 3.12 and Wasm `diff -a --strip-trailing-cr` ignored
CRLF versus LF on otherwise identical lines and reported a changed line
after Ctrl-Z. For a named first input, a redirected handle and a pipe, stdout
was `4c4\n< OLD\n---\n> NEW\n`, stderr was empty and the status was 1.

Windows MSVC ripgrep 15.1.0 and Wasm `rg -a --crlf 'TAG$'` matched before
CRLF, LF and a lone CR. Both returned the original selected bytes, empty
stderr and status 0 for a named file and for a redirected file or pipe with
the explicit `-` operand. When that operand is omitted, native ripgrep still
reads the redirected input. Wasm returns 2 with an empty stdout and a
diagnostic requesting an explicit input. [Implicit input tracking](https://github.com/moonbit-community/cmd/issues/183)

## Extensions and diagnostics

Standalone `--version` prints `<command> <package-version>` and a newline.
Standalone `--help` starts with `Usage: <command>`, includes both metadata
options and ends with a newline. Both use stdout, leave stdin unread and exit 0.

Single-dash spellings depend on the command. `grep -help` parses as `-h -e lp`,
`sleep -h` shows help and `rg -h` prints a shorter option index. Use the
double-dash forms for portable scripts. With `clear`, `column`, `free`,
`hostname`, `kill`, `ps` and `tput`, standalone `-V` reports the upstream
compatibility version. `sort -V` selects version ordering.

An unrecognized option such as `--hepl` now includes a usage summary or a
help hint when the command rejects it as an option. `echo`, `expr`, `printf`,
`test`, `true` and `false` keep their usual operand or exit-status behavior.
Other diagnostics and statuses remain command-specific. For example, diff/cmp
use 0/1/2 for equal/different/error, grep/rg use 0/1/2 for
match/no-match/error, and false normally exits 1.

| Commands | Deliberate extensions or differences |
| --- | --- |
| cat | `-E` renders CRLF as `^M$` followed by LF and preserves a bare CR. `-h` shows help. `-u` and `--unbuffered` have no effect. |
| comm, join | Named long aliases for existing short options, including comm --suppress-1/2/3 and join --field1/2. |
| od, strings | Additional long format names; strings --octal/-o. |
| ls, tree | Additional long layout/filter aliases; ls -P/--no-dereference. |
| sed, cp | sed --extended and cp --dereference-command-line. |
| base64, rmdir | base64 -D and rmdir -I. |
| echo | POSIXLY_CORRECT escape/initial -n rules, with the standalone metadata exception retained. |
| jq, jqlog | jq -l/--logs skips malformed JSON lines; jqlog is a separate JSONL adapter without jq CLI module/input effects. |
| hexdump, xxd | hexdump can discard forward stdin bytes; xxd accepts documented extended long spellings and the project metadata convention. |
| touch, test, which | touch timestamp aliases reject; test unary -a checks existence; which -s uses the project quiet-status profile. |
| curl, wget | --idle-timeout selects a body-inactivity deadline and is a project option. |

Internal metadata names such as update-mode or backup-control are not argv
spellings: use `--update=MODE` and `--backup=CONTROL`.
For jq, `-f` selects a positional filter filename; it does not consume an
attached value. Use `-f -- --arg input.json` or `-f ./--arg input.json`
when the filter filename begins with a dash.

The jq `--seq` reader recognizes ASCII RS across file and stdin boundaries.
It reports truncated records and continues parsing subsequent input. JSON output
starts each result with RS. Raw string results use the selected raw-output
terminator. With `--stream-errors`, parse errors carry their input path.

Controlled diagnostics have exact assertions where appropriate. Host error
wording and some upstream punctuation/quoting are checked at the documented
category/effect level; universal GNU diagnostic identity is not claimed.
The independent expectations live in [cases](../tests/cases/) and the
module-owned regression fixtures.

## Shared libraries

Drivers using the shared option scanner import `cli/core/args`. Existing consumers can keep importing
`cli/core/cli`, including code that matches `@cli.CliError`. Exact parsing and
GNU scanning share argument traversal. Commands still choose abbreviation,
operand ordering and diagnostic policy. A short option declared by a library
caller consumes one Unicode character. Shipped command spellings are unchanged.

`bytere.compile` and `compile_posix` reject literals above U+00FF even after a
backslash. Use `bytere.argument` to search UTF-8 as bytes or `compile_utf8` to
match Unicode scalars. Both modes report byte offsets.

`bytesearch.Teddy` preserves literal bytes and priority if the caller later
mutates its input. The `rg` prefilter uses `Teddy::from_bytes` directly.
`stream.BlockWriter` rejects reentrant writes during binary flushes. A failed
or cancelled write or flush stops further output, including deferred retries.

Commands use `moonbitlang/core/async` for binary and text I/O, task groups,
child processes and networking. Binary streams preserve arbitrary bytes.
`sh` retains the parent ends of redirected pipes until the child exits.
`curl` and `wget` share TCP and TLS through `cli/core/netops`. The `serve`
handler uses `moonbitlang/core/async/http`.

The shared byte-search code uses the standard library's experimental SIMD
package on Wasm.

All command packages target Wasm. The [core package notes](../core/README.md#notes)
list the shared libraries that also support Native test tools.
The execution tools under `tests` and `tools` remain Native.

## Validation

The [option inventory](upstream-options.md) counts pinned spellings. Both
metadata checks and regeneration reject a missing declaration. The runtime
index checks which cases, aliases and platforms the workspace actually selects.
The [test driver](../tests/harness/driver/README.md) checks one result per
selected case on the running platform. A matching upstream result still
requires any accompanying local contract to pass. The [Linux comparison](upstream-baselines.md)
checks the image entrypoint as well as the build recipe and version inventory.
Failure to start or clean up a reference container is an infrastructure error.
The HTTPS certificate cohort requires the local POSIX OpenSSL fixture.
On Windows it reports a platform skip. Host policy checks use isolated copies
of the permission profiles and their inputs. Failed and skipped scenarios
do not claim completed observations. Network invocation records never
replace command inputs or outputs.
[Published acceptance](../tests/release/README.md) can select frozen expectations
while running the checked-out ref's exact module versions. An unavailable
coordinate or mismatched version stops acceptance before the first case.
[Performance protection](../tests/benchmark/PROTECTION.md) checks both
artifact inventories against the command catalog before comparing timings.
Manual resource observations have a separate scope.

Development CI reuses a previous Linux build only for a confirmed consumer
retry within the same workflow run. The upstream driver requires the complete
set of case IDs for the selected commands. See the [validation guide](../tests/README.md).

## Documentation generation

Command READMEs use the [shared template](readme_template.md).
`options.json` keeps the complete option declaration; optional
`readme_options` selects the common subset rendered into the two-column
README table. This selection does not change parsing or help output.
Run `metadata update` or `metadata check` through the
[development entry](../tools/README.md). Keep support notes grounded in source
and executable regressions; a generated table is not compatibility evidence.
