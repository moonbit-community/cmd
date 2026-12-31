# Changelog

Dated delivery summaries. Development changes do not update published packages
until a separate release through `moon publish`.
[ADRs](docs/adr/README.md) own decisions; the
[performance guide](docs/performance/README.md) explains current algorithms.
[Frozen acceptance coordinates](tests/release/latest.json)
remain independent of candidate expectations.

Full historical reports, intermediate failures, measurements and corrections
are preserved in the
[pre-consolidation changelog](https://github.com/moonbit-community/cmd/blob/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/CHANGELOG.md)
and [ADRs](https://github.com/moonbit-community/cmd/tree/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/docs/adr).

## 2026-12-31

Development adds `cli/hub`, a MoonX entry point for the MoonHub 0.4.0 client
that shares its saved login and subcommands.

[Published 15 Mooncakes packages](https://github.com/moonbit-community/cmd/actions/runs/52925958232/job/163857191350)
from [`54f0d7b2`](https://github.com/moonbit-community/cmd/commit/54f0d7b2cf0dbc1753ee69c3057e6f0bf6e47fe3).

- `cli/core` 0.11.95 and 13 commands use opaque types for structs with only
  private fields. `jqlog` 0.2.19 follows the updated `jq` engine.
- `cli/typst` 0.1.9 uses the Typst 0.2.0 engine and pdflite 0.4.15.
- Development tooling uses gen_version 0.0.3 and moon_config 0.4.7.
  Release acceptance recognizes MoonX registry 404s for pending Wasm assets.

## 2026-12-23

[Published five Mooncakes packages](https://github.com/moonbit-community/cmd/actions/runs/51232674334/job/158249874789)
from [`34fc640a`](https://github.com/moonbit-community/cmd/commit/34fc640a6f80f5530c3f782002541113410922bc).

- `cli/jq` 0.2.22 and `cli/jqlog` 0.2.18 preserve decimal literal precision
  in comparisons, sorting, grouping, deduplication and array searches.
- `cli/tar` 0.1.32 streams uncompressed listings beyond 64 MiB.
- `cli/grep` 0.3.19 supports trailing lookahead without repetition in `-P`.
- `cli/make` 0.2.20 adds `.ONESHELL`, order-only prerequisites, global
  `override` and `private` assignments and diagnostic functions.

## 2026-12-21

- Development tooling queues Mooncakes releases, preserves every summary entry
  and retries missing Wasm assets during post-publication acceptance.
- Development expands and wraps command help, distinguishes package and
  compatibility versions, lists `sleep -h`, adds help hints for unrecognized
  options and explains missing size information in `tree`.

- Published `cli/core` 0.11.93 and 104 command packages from `47b466c6`.
  `timeout` remains workspace-only.

- Development refreshes all 105 command READMEs and the compatibility guide.
  The release candidate includes documentation updates for `true`, `false` and
  `sleep` at 0.2.7.

- Development fixes `rm` 0.2.14 so a directory that replaces a file during confirmation survives removal.

## 2026-12-20

- Development moves command, library and test I/O to `core/async`. `cli/core` 0.11.93 drops legacy stream adapters, separates file and directory cleanup and encodes Punycode directly into the label buffer.

- Development aligns workspace dependencies with the current local core, updates Unicode data, Punycode and Typst’s document libraries, and moves standalone tools to `core/path` and `x` 0.5.10.

- Development updates the Typst engine to 0.1.18 and retries failed image writes in watch mode. `jq` and `jqlog` share direct slice and ordering evaluation. Path operations use `core/path` and `pathresolve.relative_path` propagates working directory errors.

- Development fixes `curl --fail-early` so later URL expansion preserves the first error and transfers waiting for a host slot stay stopped. It simplifies curl request retries, queues each recursive `wget` URL once and reduces copying in `serve`.

- Development keeps `zip -sf` read-only during archive edits and preserves the index when `tar` append or update fails on input. It simplifies gzip exit handling and reduces copying during ZIP extraction and tar updates.

- Development fixes decimal `nproc --ignore` values, GNU option diagnostics for `whoami` and `groups`, relative command lookup after `env -C`, and conditional and touch-mode recipes in `make`. It simplifies system and terminal queries, process execution, `xargs` batching and `sh` input selection.

- Development fixes `mkdir -p` with trailing dot components, `cp -RHu` with nested links and `date` with fractional epoch seconds and clustered ISO options. It simplifies file operations, directory listings and `find` traversal and batching.

- Development rejects conflicting `grep` matchers and lets `awk` read `/dev/stdin` with custom record separators. It also simplifies `sed` pattern storage and `rg` traversal, matching, decoding and output.

## 2026-12-19

- Development fixes `sort` field offsets, key modifiers, human-readable order and disorder diagnostics, and `uniq` field handling with `-z` and large skip or width values. It also simplifies numeric formatting, expression evaluation, sorted joins, comparisons and patch application.

- Development shares binary dump rows and Base32/Base64 wrapping, batches Base32 decode output, and keeps regex address matching consistent across `csplit` pages. It also simplifies column layout, split output ownership, byte displays and checksum lists.

- Development streams formatted `cat` output and tab conversion, preserves columns across input files, and fixes `yes` options, `cat -v` high bytes, blank-separated `cut` lists and empty targets with `tr -t`.

- Development fixes `curl` and `wget` byte-range validation, preserves gzip completion across empty input and distinguishes chunk callback failures from early EOF.

- Development fixes shell `-e` in nested conditions, escaped line endings and POSIX `test -ef`. Shell callers share script completion. Find and xargs count UTF-8 argument sizes without encoding a copy.
- Development fixes `zip -ws` and `-nw` selection. Tar and unzip stream backups, protect input archive aliases and clean up interrupted file writes.
- Development reuses DEFLATE buffers and fixed Huffman tables across gzip members. Gzip, gunzip and zcat resolve their output mode in one option scan.
- Development fixes checksum manifest widths, Base64 comparisons and filename diagnostics. Invalid UTF-8 records are malformed. The checksum reader rejects unsupported digest lengths before reading.
- Development refreshes Linux mount records together and fixes local account lookup for comments, malformed records and zero-padded IDs.
- Development fixes backslash escapes in filename brackets and reuses path encodings across exclusion rules.
- Development protects occupied destinations during backup recovery and checks source aliases in `install`.
- Development fixes `ln` backup defaults and preserves hard-linked simple backups in `ln` and `mv`.

## 2026-12-18

- Development accepts trailing slashes on a missing final component in `realpath -E` and `readlink -f`, and reduces permission and path resolution work.
- Development checks temporary directory identity before recursive cleanup on filesystems with comparable IDs.

- Development corrects weekdays and week numbers around year zero, resolves recurring time zones at the calendar limits and avoids decoding standard TZif histories twice.

- Development preserves numeric prefixes whose large exponents cancel fractional places. `seq` shares binary rounding with `cli/core/numfmt`.
- Development avoids temporary digit arrays when formatting integer fields in `od`.

- Development rejects escaped non-byte literals in byte regexes and limits backreference tracking to the positions reached by each search.
- Development preserves literal search priority after input mutation and prevents reentrant or repeated output during failed binary flushes.

- Development distinguishes `tput dl N` from `dl1` and preserves `-V` when a preceding terminal type looks like an option.
- Development skips escape decoding for literal palette components and avoids repeated terminfo directory probes.

- Development moves command parsers to `cli/core/args`, keeps the original import and avoids building GNU option tables on each scan.
- Development fixes value boundaries for short options declared with supplementary Unicode characters.

- Development speeds up long tab-stop lists and writes quoted names in contiguous spans.

- Development validates release selections by canonical ID, preserves frozen inputs and reports exact MoonX startup failures before running cases.

- Development ends resource sampling after child exit and output drain, and records the actual input layout for long records.

- Development checks both performance inventories by command name, freezes the baseline before rebuilding and rejects incomplete timing windows.

- Development isolates policy checks, records the Windows HTTPS fixture exclusion and protects command outputs from network evidence writes.

- Development CI preserves failed differential workspaces with unusual filenames and reports worker startup and cleanup failures together.

## 2026-12-17

- Development checks differential selection against the runtime index, verifies the reference image entrypoint and distinguishes candidate failures from reference failures.

- Development fixes fixture cleanup after HTTPS startup errors, preserves file observations and exit status, and prevents test runs from overwriting prior reports.

- Development checks every pinned option spelling and reconciles workspace cases, aliases and platforms with the runtime index. Release selections resolve each case once.

- Development CI verifies upstream selections against the command corpus and waits for the current Linux producer on retries.

- Development aligns curl and wget resume and option handling, nl section patterns, seq precision, date offsets and fractional seconds, and stat field widths with the pinned commands.

## 2026-12-16

- Development adds 510 upstream option spellings across 25 commands. The compatibility guide records limits on process control, file metadata, language modes and archive edits.

## 2026-12-15

- Development `patch` saves mismatch backups using the shared `core` backup name selection. `tar` supports PAX global header names.

- Development `tar` avoids a second replacement at the end of a name matched by `s/.*/X/g`.

- Development `cp` adds symbolic links, parent paths, Linux mount boundaries, attributes-only and sparse copies, clone policy and transfer diagnostics.

- Development `tail` adds follow modes, retry and polling controls, Linux writer PID tracking, GNU count suffixes and historical count forms.

- Development `tree` adds `-F`, `-x`, `--device` and `--inodes`. Linux `du -x` and `stat` device and inode formats share mount queries with `find` and `tree`.

- Development `tree` adds ignore rules, file descriptions, timestamps, terminal hyperlinks and `--opt-toggle`.

## 2026-12-14

- Development `tar` adds name transforms, top-level extraction directories and per-directory ignore files.
- Development `tar` defaults to GNU headers and adds long names, PAX archives and volume labels.
- Development `tar` adds archive metadata controls, GNU and V7 headers, gzip suffix selection, default streams and warning controls.
- Development `core` supports initial permission bits and per-member modification times during archive collection.
- Development `zip` adds date filters, text conversion, comments, data descriptors and detailed progress.
- Development `unzip` adds ZipInfo listings, text conversion, lowercase member names and console extraction.
- Development `awk` adds byte mode, script search and includes, `-E` operand handling, sandbox I/O restrictions and GNU option aliases.
- Development `patch` adds normal diffs, whitespace matching, conditional output, direction controls, CRLF handling, reject formats and empty-file removal.
- Development `make` adds include paths, early definitions, environment precedence, directory messages, question mode, old-file assumptions and recipe error handling.
- Development `tree` reads path lists and tab-indented trees, writes XML and output files, and supports custom branches and HTML fragments.
- Development `install` adds content comparison, copy diagnostics and symbolic permissions. `chmod` accepts mixed octal and symbolic assignments.
- Development `sed` adds `--posix`, `--debug`, stepped addresses, relative ranges and ASCII case conversion in replacements.
- Published `cli/core@0.11.63` and 74 command updates, including `find@0.2.35`.
  The other 30 published commands keep their previous versions. `timeout` remains local-only.
- `sort` and `xxd` declare the core APIs required by their standalone builds.
- `mv`, `curl` and `tar` protect source data from conflicting move, transfer and index paths.
- `grep -m` preserves regular stdin after the selected record when printing trailing context on Linux and macOS.

## 2026-12-13

- Development `jq` and `jqlog` reject a bare `@` when compiling a filter.

- Development `find` skips later actions on an entry when its inode or mount data cannot be read.

- Development `find` accepts English months, slash dates, clock times, fixed zone abbreviations and compound relative times with `-newerXt`.

- Development `find` evaluates `-lname` and `-ilname` when link text is unnecessary and validates operands before reporting missing metadata.

- Development `find` displays expression trees, optimizer decisions and predicate success rates with `-D tree,opt,rates`.

- Development `find` supports `-inum`, `-fstype`, `-xdev`, `-mount` and `%i`, `%F`, `%D` on Linux with procfs.

- Development `find` retries failed child lookups when a later test needs the entry type or metadata and reports the error once per visit.

- Development `find -D` traces traversal, metadata lookups, the initial day boundary and child processes.

- Development `find` formats unavailable birth times and empty link targets on ordinary files in `-printf` and `-fprintf`.

- Development `find` runs `-execdir` and `-okdir` in the containing directory and batches consecutive siblings for `-execdir … {} +`.

## 2026-12-08

- Support `find -newerat`, `-newerct` and `-newermt` time operands and match GNU diagnostics for missing operands and unavailable birth-time selectors.

- Match the SELinux-disabled GNU `find` profile for `-context` and formatted `%Z` fields.

- Add GNU `find -OLEVEL` expression ordering, including its effect on vanished entries and on pure comma expressions.

- Development `find` checks trailing-slash path patterns against command-line roots using the selected case sensitivity.

- Development `find` implements the access, status-change and modification time directives in `-printf` and `-fprintf`, including GNU format warnings.

- Development `find` adds `-regex`, `-iregex` and positional `-regextype` with GNU syntax and byte/UTF-8 matching.

- Development `find` implements `-ok` confirmation and matches GNU diagnostics for `-exec` command terminators and conflicting `-delete` and `-prune`.

- Development `find -daystart` uses the local midnight boundary for subsequent time predicates.

- Development `find` implements `-warn` and `-nowarn` and checks the decimal grammar and range for `-mindepth` and `-maxdepth`.

- Development `find` supports `-ignore_readdir_race` and `-noignore_readdir_race` and observes metadata changes made by earlier actions on listed files.

- Development `find -samefile` compares filesystem identities, including hard links, and honors the selected link mode for its reference file.

- Development `find` supports `-H`, `-L`, `-follow` and the `%Y` target type. Traversal preserves directory enumeration order and diagnoses ancestor cycles.

- Development `find -type` and `-xtype` accept comma-separated file types and diagnose invalid or repeated entries. Failed deletions report the path and filesystem reason.

- Development `find` supports comma-separated expressions, `-P` and `-noleaf`, and prints matching entries when `-quit` is skipped and no output action is present.

- Development `find` reads NUL-separated starting points with `-files0-from` and writes matches to named files with `-fprint`, `-fprint0` and `-fprintf`.

- Development `column -C` defines individual columns, including width hints, formatting attributes and JSON types.
- Development `column` supports width-dependent truncation, wrapping, outlier selection and full-width padding in text tables.
- Development `column` renders ID-based trees in text and JSON and repeats flat table headings at page boundaries.
- Development `column` supports named text and JSON tables, column selection and alignment, limits on field splitting and preservation of blank lines.
- Development `strings` expands nested Binutils response files with quoted arguments and line continuations.
- Development `tar --hard-dereference` stores the contents of each hard-linked or repeated input file.

## 2026-12-06

- Development tooling adds manual all-module and single-module Mooncakes publication with exact-version skipping and `cli/core` first.

- CI attributes case and option inventory changes to their commands and can reuse a verified comparison baseline on subsequent PR pushes. Fixture setup reuses binary inputs and fixed-time operations across independent work directories.

- Development `jq --seq` reads and writes JSON text sequences, including streaming events, slurp and recovery from malformed records.
- Development `tar -C` preserves Windows drive and UNC paths and explicit relative native paths during listing and extraction.
- Development `tar` recognizes GNU cache and custom directory markers during creation, including the `-under` and `-all` exclusion variants.
- Development `tar` reads member names and positional options from files or standard input with `-T`, including NUL-separated and verbatim lists.
- Development `tar` and `du` distinguish a missing input path from a regular-file parent on Windows for directory changes and exclusion files.
- Development `tar` uses positional `-C` directories for listing and extraction, including separate output directories for selected members.

## 2026-12-05

- Development `tar` applies repeated `-C` options in order during creation and retains member names across changes of source directory.
- Development `tar` uses filesystem order by default and supports GNU name sorting during recursive creation. Multi-entry inode sorting reports the filesystem API limit.
- Development `tar` reads positional GNU exclusion files and standard input with `-X` and `--exclude-from`.
- Development `tar` implements GNU file name quoting styles and character selection for listings, link targets and diagnostics.
- Development `diff --no-dereference` handles link types and same-entry comparisons. Distinct symbolic links report the stored-target API limitation.
- Development `diff` paginates file comparisons with GNU page headers, form-feed boundaries and deferred status messages.
- Development `diff` supports forced GNU coloring and custom palettes. `ls` and `diff` share palette decoding and preserve GNU’s trailing question mark in the `^?` escape.
- Development `diff` accepts GNU's short `-L` file label and diagnoses a third label in option order.
- Development `diff` implements GNU large-file search and the default search cost limit. `--minimal` preserves the shortest edit script.
- Development `diff` merges files with GNU `-D` and supports custom group and line formats, including conditionals, numbering and literal bytes.

- Development `diff` adds GNU C function and custom regular-expression headings in context and unified output.

- Development `diff` supports GNU `-I` and `--ignore-matching-lines` across output styles and preserves nearby ignored changes according to the requested context.

- Development `diff` adds GNU side-by-side output with configurable width, tab alignment, common-line selection and incomplete final lines.

- The test runner starts the HTTP fixture for URLs supplied through text stdin or the environment and connects the pinned original to the same server.

- Development `sed` adds GNU sandbox checks for script commands and substitutions, ordered script diagnostics and case-insensitive substitution flags.
- Development `strings` adds GNU data-section scanning and target selection for ELF, Intel PE/COFF and hexadecimal object records.
- Development `curl` rejects a directory selected for ETag output before starting the transfer on Windows.
- Development `curl` reads URLs from `@FILE` or `@-`, including their output filenames and ETag option constraints.
- The command test runner accepts capability drops for isolated Docker comparisons and removes root symlink fixtures before retaining reports.
- Development `curl` sends file-backed ETag conditions and records ETags from HTTP headers and trailers. Shortening an existing regular ETag file requires open-file truncation.
- Development `chmod` supports `-f`, `--silent` and `--quiet`, continues after failed file operands, and follows directory symlink operands during numeric recursion.
- Development `chmod -R --preserve-root` protects the filesystem root and its aliases by directory identity.
- Development `chmod` follows GNU link traversal, dereference precedence and cycle handling for `-H`, `-L`, `-P`, `-h` and `--dereference`.
- Development `cksum` reports its CRC implementation with `--debug` and follows GNU option abbreviations, argument ordering and digest length diagnostics.
- Development `wc` reports its line counter with `--debug` and follows GNU option abbreviations, error ordering and file-list diagnostics.

- Development `gzip`, `gunzip` and `zcat` handle the GNU license action, option abbreviations and ordered argument errors.
- Development `gzip`, `gunzip` and `zcat` pass uncompressed input through with `-f` and follow GNU header-error recovery with repeated force flags.
- Development `gzip`, `gunzip` and `zcat` synchronize redirected regular-file output with `--synchronous` on Linux and macOS.
- Development `gzip` creates rsync-friendly streams with `--rsyncable`. All three gzip commands accept the option.
- Development `gzip`, `gunzip` and `zcat` honor performance defaults from `GZIP` and accept GNU's legacy `--bits` argument.

- Development `tar` selects numbered occurrences, starts at a named member and processes operands in archive order.
- Development `tar` excludes matching paths, backup files and version-control metadata during creation, listing and extraction.
- Development `tar` supports positional wildcard, anchoring, case and path-separator settings for member and exclusion patterns.
- Development `tar` reports archive block numbers and directories omitted by member selection.
- Development `tar` accepts names through `--add-file`, applies positional filename unquoting, and keeps readable inputs when another named file is missing.

- Development `wget` supports ignoring HTTP response lengths and saving HTTP error bodies, including their configuration settings and negative switches.

- Development `diff` supports case-insensitive filename matching in directory comparisons and exclusions, including exact-spelling matches and fixed-operand batches.

- Development `curl` supports download size limits, streaming partial output on exit 63, and ignoring HTTP Content-Length.

- Development `diff` supports GNU fixed-operand comparisons with `--from-file` and `--to-file`, and reports missing and extra operands using GNU diagnostics.

- Development `gzip`, `gunzip` and `zcat` support GNU text mode and keep-input reporting on streams. Named sibling output still requires filesystem metadata operations.

- Development `curl` supports `--no-clobber` numbered outputs and `--clobber` for server-selected filenames.

- Development `curl` supports output directories, creation of output and header-dump parents, and skipping transfers whose local destination already exists.

- Development `curl` preserves bytes in expanded request bodies and variable assignments, and matches curl 8.22.0 range reads, name diagnostics, JSON escaping and Base64 decoding.

- Development `gzip`, `gunzip` and `zcat` support GNU stream listings and verbose output, including member validation, stored names, timestamps, CRC-32 and multi-file totals.

- Development `install` supports simple and numbered GNU backups, custom suffixes and both backup environment variables. Numbered backups retain successive same-basename inputs.

- Development `install` accepts GNU target-directory options, verbose output and the traditional `-c` flag. It reports empty directory names and trailing slashes on missing file destinations with GNU diagnostics. It replaces distinct hard links and symbolic links and preserves the first installed file when source basenames collide.

## 2026-12-04

- Development `cp` and `mv` diagnose invalid multi-source targets before changing files. `mv --exchange` supports overwrite decisions and reports the missing atomic operation when a swap is required.

- Development `ls` emits GNU file hyperlinks and accepts WHEN values for coloring and classifying names.

- Development `du` and `ls` parse GNU block sizes through the full unsigned 64-bit range. `du` supports binary thresholds and reports numeric errors using the supplied option spelling.

- Development `ls` displays GNU security-context columns, accepts size units and Dired layout selection, and validates long-listing time styles and GNU option ordering.

- Development `cp` and `mv` match GNU labeling options, ordered attribute and update arguments, backup controls and operand diagnostics. `mv --debug` reports renamed and skipped targets.

- Development `install` supports default, explicit and preserved context requests under the pinned GNU build’s labeling rules.

- Development `mkdir` accepts GNU security-context options, long abbreviations and ordered diagnostics.

- Development `free` adds procps-ng units, human-readable, one-line, low/high and commitment reports, interval sampling and the reference version flag.

- Development `tty` accepts `--quiet`, GNU long abbreviations and option precedence. Usage and stdout failures return statuses 2 and 3.

- Development `grep` supports GNU `--color`, contextual match spans, newline-separated patterns and GNU `-L` exit status.

- Development `id` and `groups` accept Linux login operands and local group memberships. `id` also resolves numeric UIDs and emits GNU multi-user NUL delimiters.

- Development `id` accepts the historical `-a` flag, implements GNU option conflict handling and matches the pinned `--context` diagnostic.

- Development `strings -U` supports GNU Binutils 2.44 Unicode display modes for files and stdin.

- Development `diff` and `du` report empty list filenames consistently on Windows, Linux and macOS.

- Development `strings` extracts printable text from 16-bit and 32-bit units in both byte orders and supports all ASCII whitespace and numeric minimum lengths.

- Development `du` accepts binary depth values, reads GNU-style exclusion lists and preserves leading BOMs in NUL-delimited paths.

- Development `diff` filters directory entries with `-x` and `-X`, and starts a top-level directory comparison at `-S FILE`.

- Development `diff` supports ed and RCS edit scripts, minimal comparisons and configurable matching edge lines.

- Development `diff` supports tab-aware comparison, configurable tab expansion, aligned change markers and empty-line formatting.

- Development `gzip`, `gunzip` and `zcat` support custom input suffixes, GNU suffix lookup and recursive directory processing for stdout and integrity checks.

- Development `sed` supports `l` with configurable wrapping, exit codes for `q` and `Q`, filename output with `F`, clearing pattern space with `z`, and scripts from standard input.

- Development `curl` supports HTTP and local file ranges, per-URL uploads and output names, `--out-null`, `--remote-name-all` and `--path-as-is`. `-i` and `-I` use the selected output and `-D` saves headers for all URLs.

- Development `truncate` handles GNU size suffixes, repeated relative sizes, and zero I/O block units. Nonzero block counts report the missing filesystem metadata.

- Development `clear` matches ncurses version output, usage errors and unknown-terminal diagnostics.

- Development `tput` supports ncurses batch input, chained capabilities, standard string parameters, verbose warnings and clear without erasing scrollback.

- Development `zip` reads names from stdin, filters archive members, flattens paths and previews new and existing archives. It records modification times and honors Info-ZIP’s stored suffixes, `-n` and Deflate size selection.

- Development `wget` checks remote resources with `--spider` and supports custom User-Agent and Referer headers.

- Development `unzip` supports wildcard includes and exclusions, case-insensitive matching, basename extraction, archive comments and short or verbose metadata listings.

- Development builds support curl `-0`, `--http1.0` and `--http1.1`. The curl option inventory now uses the pinned release parser table, including dotted versions and compatibility aliases.

- Development builds let `du -x` measure named files and directories whose children are all excluded or absent.

- Development builds support `gzip -c FILE` with the original basename and modification time. The gzip commands accept `-N` and `--name`, read legacy member headers and report GNU trailer diagnostics.

- Development: `rm --one-file-system` handles file and flat directory operands and reports the device-ID requirement for nested directories.

- Development: `tree` supports name, version, time, size and enumeration order, directory grouping, filename quoting and compact JSON. Explicit directory links list their contents. Link sizes use no-follow metadata.

- Development: `xxd -R` supports ANSI byte coloring for addressed hexadecimal, little-endian, binary and EBCDIC dumps.

- Development `tar` strips leading path components on extraction, writes separate listings and reads concatenated archives with `-i`. New archives use 10 KiB records by default and accept explicit record sizes.

- Development `curl` adds JSON request bodies, encoded URL queries, automatic Referer, per-status POST redirects, HTTP error body retention and progress control. It reads `@-` request data in argument order and reuses it across transfers.

- Development builds add logical and physical symlink traversal to `realpath`, custom record separators and output announcements to `split`, and positional arguments and file bindings to `jq`.
- `grep` adds directory and device actions, exclusion lists, logical link traversal, numeric context, tab-aligned prefixes and line-buffered output.
- `xargs` accepts argument files, strict batch size limits, logical EOF markers and per-child slot variables. Children receive EOF when xargs reads items from stdin. Optional `-i` and `-l` values, continuations and grouping precedence follow findutils. `-o` gives each child the controlling terminal.

## 2026-12-03

- `cp` and `mv` accept explicit target directories and source slash stripping. `ls` adds filename filters, version and extension sorting, file-type indicators and NUL output. `date -f` reads dates by line, Make reads repeated `-f` inputs in order and Linux `uptime -s` displays the boot time.

- `grep` supports per-file match limits, stdin labels and NUL filenames. `tar` adds verbose listings and recursion controls. `mktemp -u` prints an unused name. Compression and header-selection commands accept additional upstream aliases.

- `jq` and `jqlog` support dynamic membership, type selectors, numeric decomposition and scaling, hyperbolic functions, conversions and binary search. `jq` adds ASCII and NUL-delimited output. `rg -z` searches gzip files.

- Development builds add bounded-depth `du` output, UTF-8 character selection in `cut`, regional UTF-8 locale detection, and NUL-delimited `rev`.
- `du` also accepts NUL-separated roots, exclusions, thresholds and time styles. `stat` accepts formatted timestamps and `--printf`. `date` adds file reference times, RFC 3339 and calendar fields.
- GNU Make supports text and filename functions, substitution references and lazy conditionals. `sed` supports transliteration, separate files and NUL records. `sort` reads NUL-delimited filename lists.
- `find` supports case-insensitive globs, ordered actions and early exit. `join -j` selects both keys. `xxd` supports decimal offsets and capitalized C identifiers. Command declarations include additional upstream aliases.

## 2026-11-30

- Development builds emit jqlog records before pipe EOF and implement GNU filename version ordering in sort.

- Development builds share HTTP response framing, range validation and tab-stop parsing across the curl/wget and expand/unexpand pairs. Command help uses generated text directly.

- Development versions use mooncry for streaming SHA-1 and share the IEEE CRC-32 implementation between `cksum -a crc32b` and gzip.
- Gzip format errors report the operand and cause with stable diagnostics.
- Use standard binary search for public suffixes and IDNA ranges, and standard hexadecimal formatting for HTTP upload chunks.
- Align the development test harness and standalone tools with
  `moonbitlang/x` 0.5.9. Use the standard environment API for exit statuses
  in the benchmark launcher and the rg process fixture.

## 2026-11-29

- Development versions preserve filesystem path lookup through symbolic links and `..`, honor the creation mask for transfer and tee outputs, and retain input after positive `head` counts.
- Read selected ZIP members independently, enable implicit POSIX stdin in rg, and use the standard incremental DEFLATE encoder for gzip compression.
- Correct `wc` column padding for regular files on POSIX stdin and align workspace dependencies on `moonbitlang/async` 0.22.11 for shared timers.

## 2026-11-28

- Published 104 MoonX command versions (23 first releases and 81 updates) and their
  `cli/core` dependencies at 0.11.3 and 0.11.10. [Three-platform release acceptance](https://github.com/moonbit-community/cmd/actions/runs/46149462673).

- Add POSIX single-file `cp --remove-destination --no-preserve=mode` with hard-link, symbolic-link and failure-side-effect checks.

- Add Wasm tput, clear, redirected-input tty, signal-name lookup and the standalone test -t redirection predicate.
- Add an unpublished Wasm awk command for UTF-8 records, pattern-action programs and local file redirection.

- Add C.UTF-8 matching to grep and apply GNU uppercase byte order in join -i.
- Extend the system-query profiles with the local identity report, GNU operating-system label and process table fields.

- Add Wasm development profiles for uname, hostname, id, whoami, groups, nproc, ps, uptime and free.
- Add C.UTF-8 character counting and display widths to wc, fold, expand, unexpand and column.
- Add regular-file name following and rotation recovery to POSIX `tail -F`
  in the development version.
- Correct cat -E rendering of CRLF across input boundaries.

- Add POSIX file identity comparisons to the development version of `test`.
- Match GNU patch when replacing a default reject file in the development version.
- Expand regular-file symbolic permission expressions in the development version of `chmod`.
- Support explicit rename-only moves with `mv --no-copy` in development.
- Use the Windows GNU default binary marker for untagged checksum records.

## 2026-11-27

- Add Wasm development profiles for stat, du, df, readlink, install and
  truncate. Share the realpath resolver with readlink.
- Add development candidates for tar, zip and unzip. They read and create
  ustar/gzip or stored/deflated ZIP archives using the bounded archive filesystem
  routines in cli/core.

- Migrate eleven command drivers to standard-library asynchronous I/O on MoonBit
  1.0 RC1. These patch versions are development candidates.
- Use x file identity for equal-time POSIX mv update and interactive moves.
- Move curl and wget transport to standard TCP and TLS and serve to the
  standard HTTP listener. Preserve the clients’ byte-level HTTP framing.
- Use standard child processes for env, timeout, xargs and shell redirections.
- Migrate checksum and gzip codecs, binary comparison, numeric output and
  byte-formatting commands to standard async I/O.
- Move grep, sed and sort record processing and rg stdout to standard binary I/O.
- Migrate fourteen stream consumers to standard binary readers and writers,
  preserving bounded reads, record ownership and partial-write behavior.
- Update the workspace for RC1's implicit async runtime, standard SIMD package,
  buffer and collection APIs. Use x 0.5.9 in command modules that depend on x.

## 2026-11-18

Development candidates; publication follows validation.

- Update buffer capacity labels, integer parsing and rg trait calls for the
  MoonBit 2026-11-17 toolchain. Prepare core 0.11.2 and patch versions of the
  26 affected commands, retaining numeric grammar and output behavior. Upgrade
  Typst's pdflite dependency to 0.4.2 for the compiler's trait-method rules.
- Use the current MoonRun test-range argument for wget's isolated timeout
  regression and regenerate JSON decoding interfaces for the test harness.

## 2026-11-17

Development candidate; no package publication.

- Prepare serve 0.1.5 with a public `static_files.Directory` constructor and
  per-request handler. Support concurrent independent roots and mounted routes
  through caller-owned listeners while preserving CLI behavior and path checks.

## 2026-11-16

Published packages.

- Publish core 0.11.1 and all 81 releasable Wasm commands through `moon publish`,
  including jq 0.2.10 and jqlog 0.2.8 with the shared engine. Verify every
  uploaded coordinate, source archive checksum and registry build; timeout
  remains local-only.
- Final-coordinate local MoonX acceptance passes 3,890 checks with 40 declared
  skips and no failures. Freeze 4,045 independent case definitions and 3,849
  selected IDs, retaining every historical ID and alias. Required development
  checks and the final three-platform gate, including the pinned Linux
  comparison, are linked from [PR #132](https://github.com/moonbit-community/cmd/pull/132).
  The initial typst download timeout remains recorded separately.
- Verify 508 command README/metadata checks and two core/jq public API examples
  against published packages. Publish gzip 0.1.8 to correct its named-input
  example to include `-n` and expose that existing option in its README. Remove
  stale jq/jqlog candidate wording and explain registry-index refresh for
  unversioned MoonX.

## 2026-11-15

Release preparation; publication results are recorded under 2026-11-16.

- Prepare core 0.11.1 and new coordinates for all 81 releasable commands,
  including the jq 0.2.10 / jqlog 0.2.8 shared-engine candidates. Bind published
  core consumers to 0.11.1, update independent version expectations, and retain
  timeout as local-only. This batch delivers the command restructuring,
  Wasm-only product targets and refreshed usage documentation.

Development candidates; no new package publication.

- Remove architecture/naming scanners, generated-version source checks and the
  separate candidate-consistency CI gate. Generate release candidates explicitly;
  retain registry validation during execution and the existing behavior assertions.
- Retire the issue #34 jq/HTTP collectors and the October grep resource launcher;
  preserve captured expectations and product regressions. Consolidate validation
  entry points, check generated inputs once on Linux, share prepared artifacts
  before tests, and reuse publication/resource tool builds. Keep cache writes on
  main and require both Linux correctness and applicable upstream comparisons.
- Restructure all 82 command roots as entries into `internal/driver`; move
  substantive parsing, formatting and ordering domains into owned packages,
  relocate package corpora and separate development tools from real-command
  tests. Preserve the initial jq/jqlog candidate work and published versions.
- Generate parser bindings, structured help, fixed defaults, README option
  tables and catalog metadata from each command's `options.json`. Resolve
  selected publication coordinates once from `moon.mod`, retaining independent
  frozen expectations and refusing missing versions without fallback. All 183
  saved help/version observations remain byte-identical.
- Restructuring validation passes 2,720 Wasm package tests, 246 Native tool
  tests and 4,091 macOS command checks (3,990 semantic passes), with 40 declared
  platform skips. Of 83 isolated product modules, 82 build and test; jqlog
  requires the unpublished jq 0.2.10 candidate, while their isolated two-module
  workspace passes 588 tests. Linux differential remains failed: 2,756 passes,
  97 failures reproduced with identical diagnostics by original artifacts, and
  41 infrastructure-unavailable cases. The final six-domain rerun retains only
  the pre-existing od EOF failure. Preserve the intermittent touch snapshot
  failure reproduced with both old and new artifacts; see ADR-0003. These results
  do not replace required CI, publication acceptance or performance qualification.
- Repair stale-oracle acceptance and the local Linux reference environment:
  profile 3 verifies image-contained recipes and every inventory executable,
  rejects inventory stderr, and checks the GNU printf ABI profile. The original
  138-case rerun passes 132; matching CI's umask resolves mkdir separately, for
  133 original cases passing at their existing limits, including all 41 formerly
  unavailable cases. Five network aggregate deadlines remain exceeded under
  full-system QEMU. Temporary extended-budget diagnostics remain outside the
  candidate source and cannot pass the original deadline gate. Tool regressions
  pass 248 tests; the candidate retains every original assertion and deadline.
  Product sources, versions and frozen published expectations are unchanged by
  these repairs; retain the failed local runs as historical evidence.
- Preserve README line endings during metadata generation and retain imported
  package fixture bytes on Windows checkouts. The CRLF checkout check verifies
  all 82 metadata declarations and 21 byte-identical package fixture files.
- The [native Linux rerun](https://github.com/moonbit-community/cmd/actions/runs/43682839998)
  at `7f69162a` passes all 2,894 selected upstream comparisons with no failures or
  skips, resolving the original 97 failures and 41 unavailable records. All five
  network scenarios pass their original deadlines. Linux and macOS development
  checks pass in that run; its Windows metadata failure is retained and repaired
  separately. Required development checks for the final source, exact-coordinate
  publication acceptance and performance qualification remain separate gates.
- Prepare jq 0.2.10 with a small public value-filter engine and jqlog 0.2.8
  consuming it. Maintain one parser/evaluator and one jq-owned AST adaptation;
  preserve both command entries and jqlog's JSONL admission and per-line output.
- Align jqlog with jq's lexical functions, `elif`, Boolean and generator
  semantics. Keep module loading and shared input cursors in jq's CLI; preserve
  imported test coverage and independent published expectations.
- Local validation passes 2,708 Wasm package tests, 235 Native tool tests and
  4,088 macOS command checks, with zero failures and 40 declared platform skips.
  Architecture checks and an isolated two-module build against published
  dependencies pass. These results do not replace three-platform CI or release
  acceptance.

## 2026-11-14

Published coordinates; exact-version acceptance is a required merge gate.

- Publish core 0.11.0, curl/wget/jqlog 0.2.7 and jq 0.2.9 from `88ae2f4`
  after [required CI](https://github.com/moonbit-community/cmd/actions/runs/43600816824),
  then serve 0.1.3 from `af26ce8` after its
  [required CI](https://github.com/moonbit-community/cmd/actions/runs/43603224438).
  All six uploads succeed on their first attempt; registry builds and source
  archive checksums are verified. Keep the other 76 command coordinates unchanged
  and timeout local-only. Serve 0.1.3 releases the existing async 0.22.9
  connection-reuse behavior without replacing immutable 0.1.2.
- Preserve HTTP/Cookie octets through command-owned admission, jar save/reload
  and request output; add supported Curl/Wget configuration dialects and Curl
  header files/removal. Own jq and jqlog parser/evaluator code under their
  separate internal packages, retaining attribution and removing MoonJQ.
  Jq adds incremental stream events, module linking, lexical parameters and
  shared resumable `input`/`inputs`, preserving short-circuiting and partial output.
  Fresh fixed-oracle controls cover 207 two-process HTTP cases, 50 stream cases,
  115 module/input CLI cases and 57 evaluator cases. Development CI passes
  3,247 Wasm package tests, 231 Native tool tests and 2,894 Linux comparisons.
- Retain all 3,828 earlier frozen case IDs, add 171 definitions and update 18
  independently specified metadata/diagnostic or fixture bindings. The published
  inputs contain 3,999 definitions and select 3,754 IDs, including three retained
  independent Linux oracle scenarios for unchanged commands. Local full exact
  MoonX acceptance passes 3,709 semantic checks with zero failures and 40 declared
  platform skips. [Three-platform exact-version acceptance](https://github.com/moonbit-community/cmd/actions/runs/43609556174)
  uses these same frozen inputs for all 81 coordinates and pinned Linux comparison;
  the complete result is a merge gate, separate from development CI.
- Preserve the first local acceptance failure: two serve 0.1.2 scenarios expected
  the newer workspace's connection reuse. The maintainer authorized serve 0.1.3,
  followed by a fresh complete rerun; no assertion was weakened. Missing historical
  captures remain historical claims. This release does not establish full upstream
  parity or formal performance acceptance.
  The [first CI after promoting the frozen baseline](https://github.com/moonbit-community/cmd/actions/runs/43606401813)
  exposed a dependency-inventory test that rejected retained core 0.10.0 pins
  after core 0.11.0 became latest; keep those unchanged consumer bindings valid.
  The [first remote acceptance run](https://github.com/moonbit-community/cmd/actions/runs/43605884116)
  retained three Windows Wget authentication failures with no proxy requests.
  Align the fixture's case-insensitive proxy environment with the other network
  scenarios, preserving all authentication expectations for the complete rerun.
  Linux also exposed MoonX cache files under fixture-owned `HOME` directories in
  115 jq comparisons. Anchor the launcher's `MOON_HOME` before fixture overrides;
  preserve all command filesystem observations and rerun complete acceptance.
  The [proxy-fix rerun](https://github.com/moonbit-community/cmd/actions/runs/43607893212)
  passed macOS and Windows; its obsolete Linux launcher run was superseded by
  the complete cache-isolated rerun, retaining the original failure evidence.

## 2026-11-11

Development only.

- Upgrade workspace modules and test tools to `moonbitlang/async@0.22.9`,
  keeping one async baseline. In `serve`, stream file bodies through the HTTP
  fixed-length path; large chunks avoid the send-buffer copy without
  passthrough, so successful responses keep the connection open. Published
  coordinates and their independent expectations remain unchanged.

## 2026-11-10

Development only.

- Switch cat, chmod, dirname, printenv, rev, rmdir, touch, tr, unlink, wc and
  which directly to standard-library argparse, preserving their command-owned
  metadata, diagnostics and exit statuses. Add 36 argument regressions without
  replacing existing or published expectations. Defer consumers needing option
  occurrence order or syntax the public API cannot express; see ADR-0003.
  Local Wasm and Native tool tests pass, as do all 36 new contracts. Full local
  functional acceptance retains a touch observation failure reproduced on
  unmodified HEAD and a block-device fixture blocked by local sudo permissions;
  the Docker oracle is unavailable in this environment.
- Generate package version constants for all 82 command modules from their
  `moon.mod` files with pinned `gen_version@0.0.2` pre-build rules. Use those
  constants for version output and generated metadata, preserving package
  versions and the independent published expectations.

Published and accepted through exact-version MoonX.

- Publish core 0.10.0 and 80 command updates in serial order from source
  `dec64de7`, after [three-platform development checks and Linux comparison](https://github.com/moonbit-community/cmd/actions/runs/42752161098).
  Verify all 81 uploads, registry builds and archive checksums. Keep echo 0.2.4
  unchanged and timeout local-only; the released inventory contains 81 commands.
  Five transient upload failures were confirmed absent before retrying; their
  original failure logs are retained.
- Preserve all 2,850 earlier frozen definitions, add 978 independently specified
  regressions, and update 98 version/HTML metadata or help expectations.
  The published baseline contains 3,828 definitions. Local acceptance passes
  3,517 semantic checks. [Three-platform exact-version MoonX acceptance](https://github.com/moonbit-community/cmd/actions/runs/42758620841)
  passes all 81 coordinates: Linux 3,532, macOS 3,517 and Windows 2,954 semantic
  checks, plus 2,667 pinned Linux differential checks, with zero failures.
  Declared platform exclusions remain explicit in each run's results.
- Retain the [first acceptance failure](https://github.com/moonbit-community/cmd/actions/runs/42756840161):
  eight stale help expectations were reconciled with the pre-existing independent
  tests and reviewed help changes before the complete rerun. Local Typst startup
  initially hit official prebuild download timeouts; download and verify the
  official SHA-256 before caching it, then rerun complete local acceptance in a
  fresh report directory. No performance qualification is claimed.

## 2026-11-09

Development only.

- Prepare `serve` 0.1.2 with version output matching its package version and
  verify the `-V` alias against the same metadata contract. Use `@latest` in
  user-facing MoonX examples and distinguish published 0.1.1, its incorrect
  0.1.0 version output, and the unpublished 0.1.2 candidate.

- Return command-specific filesystem, arithmetic, filter, tab and download policies
  to their commands, preserving assertions and optimized loops. Core now performs
  scoped streaming transport; equivalent TZif conversion uses released x/time,
  retaining POSIX and legacy compatibility. See [ADR-0003](docs/adr/0003-streams.md).

- Retire the per-assertion proof/source-sealing chain. All 594 Cookie and 73
  authentication records execute beside their owners, while real command events
  and complete required Linux differential remain. Prepare products/tools once,
  reuse compatible oracle workers, unify scenario modes and keep the three required
  platform checks. Original expectations, cleanup and complete-result checks remain.

- Refresh declared MoonBit and CI Action dependencies, remove unnecessary Nushell
  setup, and limit upstream selection to functional changes. Plain documentation
  and license notices select none. Three warm runs have three-platform critical
  paths of 9:00–11:18; complete mandatory gates take 15:41–20:12 warm and 27:09 cold.
  [Counts, cost boundaries and runs](tests/README.md#ci-timing-observations-2026-11-09)
  remain explicit. No package is published; frozen acceptance coordinates are unchanged.

- Write successful `serve` file bodies directly to the socket instead of
  through the 1 KiB HTTP send buffer; these responses now close the connection.

- Use the standard MoonBit argument parser for `serve`, including generated
  help, attached port values and usage diagnostics for invalid arguments.

- Repair Wget Domain admission and Curl saved Domain dots, creation order and
  cookie-file reload/save timing. Preserve HTTP response bodies before Curl
  retry decisions, with independent request, output and file-state controls.
  Invalid-byte jar/header handling and full grammar remain explicit work.

- Repair Wget Expires date grammar, short-year mapping, UTC normalization and
  invalid-date ordering with an independent C-locale parser and frozen real
  process controls. Retain Domain/configuration and publication boundaries.

- Repair Wget numeric Cookie expiry parsing, explicit deletion versus retained
  stale entries, permanent zero timestamps and saved integer rounding. Retain
  independent fixed-oracle expectations and separate clock-sensitive controls;
  date/Domain/configuration work and publication remain outstanding.

- Repair Wget URL/option credential precedence, per-hop Basic challenges and
  hostname caching across ports and operands. Correct uncovered 401 exits,
  empty URL usernames and attached authentication booleans with independent
  raw request and binary replay controls; broader #34 work remains open.

- Repair Wget cookie port isolation, persistent jar interpretation, domain-chain
  spelling, quoted attribute extraction and sticky deletion. Verify real request
  fields and saved/reloaded state against finite fixed-oracle expectations;
  complete numeric/date grammar and the remaining #34 work stay open.

- Add a pinned Unicode 15 URL-host converter for workspace curl and wget,
  retaining command-specific input encoding and whole-host fallback. Preserve
  structured host identity across redirects, credentials, cookies and public
  TCP/TLS connections. Full Cookie Domain, IRI and configuration dialects remain
  open under #34; published coordinates are unchanged.

- Repair workspace curl cookie-prefix validation, normalized jar paths, Secure
  origin/overlay rules and host-only replacement identity. Preserve Wget's
  distinct security behavior; complete jar dialects remain open under #34.
  Published coordinates are unchanged.

- Add complete pinned ICANN/PRIVATE cookie suffix admission and Curl's exact
  suffix host-only conversion and original domain case in saved jars. Retain
  case-insensitive identity/overlay checks, Wget's imported-file and rejected-domain
  deletion policies, independent
  raw input and full-list oracle checks; advance oracle PSL data in profile
  revision 2. URL IDNA and the remaining #34 dialects stay open.

- Repair unpublished curl repeated request fields, ordered response fields and
  Basic challenge-list recognition. Replace lossy header observations and the
  misbound Wget Cookie redirect claim with real wire coverage. Retain successful
  network launch, wire and oracle receipts in CI artifacts; #34 remains open
  for its remaining protocol, cookie, configuration and jq work.

## 2026-11-08

Development and publication.
- Repair the unpublished mkdir candidate's standalone build against its declared
  published core dependency after package consolidation. Preserve numeric mode
  grammar and mark find/test examples as unpublished candidates. Publication
  remains separate from development validation.
- Repair unpublished ln recovery diagnostics to retain creation and restoration
  failures together with destination/backup paths. Assert real file states and
  preserve cancellation after committed creation; published packages are unchanged.
- Repair unpublished Wget Basic rejection status to 6 and preserve its ordering
  with HTTP and network failures across URL operands. Retain Curl's HTTP status
  behavior, with wire and CLI regressions. Published coordinates are unchanged.
- Repair unpublished ln/mv numbered backups to advance after the highest valid
  version instead of filling a gap. Preserve old contents, propagate scan errors,
  handle decimal versions beyond machine integers, and refuse competing numbered
  backup replacements in existing mode. Add shared and CLI
  regressions; published packages and frozen expectations remain unchanged.
- Repair unpublished env/make parent-path handling: retain missing components
  and symlink traversal, and resolve each make working-directory change before
  later paths. Add cwd, recipe-selection and no-execution regressions. Published
  coordinates and frozen expectations remain unchanged.
- Refine the unpublished simplification: consolidate small packages and test
  ownership, use direct names, remove redundant error branches and checks, and
  fix Wget's multi-URL exit precedence. Retain independent CLI regressions,
  imported corpora and frozen published expectations. Performance work remains
  deferred; this change does not publish or select new package versions.
- Prepare an unpublished repository simplification candidate: move validation
  metadata out of core, reduce implementation-only APIs and unreachable rg/Typst
  adapter states, merge identical tests, and remove redundant buffering work.
  Preserve CLI contracts, imported corpora and frozen published expectations.
  [ADR-0003](docs/adr/0003-streams.md#repository-simplification-dispositions)
  records ownership and the maintainer's decision to defer performance
  qualification and optimization to a separate stage. Required three-platform
  [development CI](https://github.com/moonbit-community/cmd/actions/runs/42459222677)
  passes the implementation; no package is published by this change.
- Integrate the serve candidate with the subsequent diagnostics, shell/make and
  filesystem work. Preserve both sets of command contracts and the independent
  published snapshots; serve remains unpublished among 82 local modules. Isolate
  macOS scenario fixtures from background indexing while retaining exact
  timestamp preservation checks.
- Develop issue #29 candidates find 0.2.6, mkdir 0.2.7 and test 0.2.4:
  repair metadata size/time predicates, standalone test argument precedence,
  find action/error ordering and postorder snapshots, and honest mkdir parent
  permission/Windows setter boundaries. Add real special-file, sparse-file,
  time/reference, partial-effect and Windows metadata contracts. Three-platform
  development, exact-version publication acceptance and final independent audit
  remain pending; the published coordinates below are unchanged by preparation.
- Extend the finite shell/make language profile with arithmetic side effects,
  backticks, expanded here-documents, standard-stream aliases, loop levels,
  printf/test, variable/export recursion, secondary expansion and SHELLSTATUS.
  Preserve named/default export policy, recipe expansion/environment phases,
  contextual syntax rejection, complete EOF continuation and unexpected
  child-output failures without replay. Existing POSIX FIFO jobservers retain
  exact token ownership/return; descriptor pipes, Windows semaphores and server
  creation remain explicit API boundaries.
- Publish core 0.9.5, make 0.2.8, sh 0.2.9 and split 0.1.10 from `273ea9f`
  after [actual-main development CI](https://github.com/moonbit-community/cmd/actions/runs/42425407212)
  and independent audit. Apply the POSIX trailing-slash directory requirement
  to every file predicate and both timestamp operands, including the macOS 15
  file-link gap found after the size repair. Verify all four successful uploads,
  registry builds and package checksums. Retain the other 77 coordinates:
  80 published commands among 81 local modules, with timeout local-only.
- [Exact MoonX acceptance](https://github.com/moonbit-community/cmd/actions/runs/42426809418)
  passes all 80 coordinates: local macOS 2,984/0/31, Linux 2,993/0/28,
  macOS 2,984/0/31 and Windows 2,734/0/281 (pass/fail/platform exclusions).
  Independently audit all receipts, the fixed Linux oracle and all six required
  oracle scenarios. Freeze 2,850 definitions, including 380 F31 cases: retain
  all 2,802 previous IDs with six metadata output updates and 48 additions.
  The new POSIX cases pass on Linux/macOS and have explicit Windows exclusions;
  the existing Windows path regression passes. Each development platform passes
  1,994 Wasm product tests and 205 Native test-tool tests. Isolated make/split
  sources pass 44/8 Wasm tests; all three consumers exercise the uploaded core.
  Sh has no package tests of its own.
- Earlier core 0.9.2, 0.9.3 and 0.9.4 releases retain their dated coordinates,
  counts, exclusions and upload failures in the
  [preceding release record](https://github.com/moonbit-community/cmd/blob/273ea9ff3e0f045189cb3f3f5837d63c297b6c8c/CHANGELOG.md#2026-11-08).
  Later independent audits found size, export and raw-path omissions; earlier
  successful finite acceptance did not establish those missing behaviors.
  Current receipts establish finite correctness, not full GNU/POSIX parity or
  formal performance acceptance.

## 2026-11-07

Development and publication.

- Repair the finite diagnostic and extension profile for issue #22: preserve
  Base32/Base64 failure prefixes and canonical padding, apply rmdir's actual
  removal/ignore policy, honor echo's POSIX environment, and preserve option
  values and literal operands during alias normalization. Correct ordinary
  usage statuses, name project aliases, reject private parser keys, and match
  jq's file-mode flag semantics. Sort/tac protect owned temporary cleanup
  against their existing published core interfaces, including cancellation.
- Publish tree 0.1.6 with name-only, non-following link entries in text, JSON and
  HTML. Dangling/cyclic links no longer abort a normal listing; `-d` selects real
  child directories while retaining explicit operands. Selected-link sizes and
  target-dependent colors retain explicit rejection contracts.
- Publish 46 changed command coordinates from `847e66a` after
  [three-platform development CI](https://github.com/moonbit-community/cmd/actions/runs/42377993139)
  and independent source/receipt audit. Keep core 0.9.1 and the other 34 command
  coordinates unchanged: 80 published commands among 81 local modules, with
  timeout local-only. Verify every upload, registry build and package checksum;
  retain the failed tail transport attempt before its verified successful retry.
  Exact coordinates and 2,470 independently frozen definitions were recorded in
  [latest.json](https://github.com/moonbit-community/cmd/blob/20772c0/tests/release/latest.json)
  and [latest-cases.json](https://github.com/moonbit-community/cmd/blob/20772c0/tests/release/latest-cases.json).
- Exact-version MoonX acceptance passes all 80 coordinates: local macOS has
  2,609 passes, zero failures and 28 platform exclusions;
  [published CI](https://github.com/moonbit-community/cmd/actions/runs/42379717812)
  has Linux 2,618/0/23, macOS 2,609/0/28 and Windows 2,427/0/210
  (pass/fail/platform exclusions). Linux includes the fixed upstream oracle,
  all four Linux-only oracle scenarios and 126 F17 differential cases. Each
  platform's development checks pass 1,899 Wasm and 204 Native test-tool tests;
  isolated sort/tac packages pass 34/14 Wasm tests against core 0.9.1/0.9.0.
  These receipts do not establish full upstream parity or formal performance
  acceptance; older releases retain their dated evidence in Git.

## 2026-11-06

Development; no publication.

- Add the local `cli/serve@0.1.0` candidate: static GET/HEAD, MIME types,
  index.html, canonical root checks and launcher-supplied Wasm policy. Keep
  directory listings and SPA/upload features out of scope. Concurrent hostile
  path replacement remains an explicit public-API boundary. Published coordinates
  are unchanged.

- Upgrade workspace modules, standalone test tools and the rg child fixture to
  `moonbitlang/async@0.22.7`. Keep one dependency baseline and update the active
  compression-review descriptions and touch diagnostic to match. Existing
  command support boundaries and published coordinates remain unchanged.
  Preserve sort's empty random-source diagnostic across host error-code changes
  by rejecting that operand before opening it.
- Follow the official `latest` toolchain and core in development, published
  acceptance and resource workflows. Retain resolved-version logs and include
  them in compilation cache keys. The former 0.10.19 host fails restricted-policy
  standard-stream initialization after the async upgrade; latest includes the
  acquired-handle file-kind fix.
- Expose existing cleanup guarantees as `nocancel` and protect temporary-file
  cleanup. Keep ln/mv destination rollback cancellable after a committed mutation,
  with a regression preserving the moved file and backup. Keep output flushes
  cancellable under backpressure, with local warning declarations and a serial/parallel paste
  cancellation regression. A deterministic atomic-commit regression catches
  the previously leaked temporary file on cancellation. Strict checks retain
  every other warning.
- Launch rg's process fixtures with Moon's `--quiet` so dependency build notices
  do not contaminate the fixture's stderr. Preserve the exact stream/status and
  cancellation assertions while isolating build-tool notices.
- Standard local macOS validation on latest passes 1,886 Wasm package tests,
  204 Native tool tests and 2,520 functional checks, with 21 platform exclusions
  and zero failures. Strict product/tool/script checks, architecture, generated
  index consistency, coverage proofs, interfaces and formatting pass.

## 2026-11-05

Development and publication.

- Publish the first `cli/typst@0.1.0` from `c3f5973` after
  [three-platform main validation](https://github.com/moonbit-community/cmd/actions/runs/41952232874).
  Verify the upload and registry build. Migrate the CLI, document environment,
  font/package discovery and watcher while retaining the external
  `moonbitlang/typst@0.1.10` engine. The pure MoonBit Wasm adapter uses public
  APIs for binary standard streams and output-error propagation.
- Exact-version MoonX acceptance covers all 80 coordinates. Local macOS passes
  2,361 checks with 21 platform exclusions; [published CI](https://github.com/moonbit-community/cmd/actions/runs/41957907959)
  passes Linux 2,368/18, macOS 2,361/21 and Windows 2,206/176 (passes/skips), all
  with zero failures, including seven pinned Typst 0.15.1 evaluation comparisons.
  Promote only Typst and its 21 cases; preserve the previous 79 coordinates and
  frozen expectations. Timeout remains local-only among 81 modules. Local first
  downloads timed out; official prebuild bytes were SHA-256 verified and cached
  before the successful MoonX run. No workspace-built Wasm replaced the release.
- Development validation passes 1,884 Wasm package tests (84 for Typst), 204
  Native tool tests and 2,520 local macOS functional checks, with 21 platform
  exclusions and zero failures. Typst assertions cover metadata without stdin
  consumption, evaluation/imports, PDF file/stdout identity, PNG dimensions,
  pages, dependency output, output failure and watch recompilation. Retain
  explicit feature/platform limits and an untimed disposition; this does not
  establish full upstream parity or performance acceptance.
- Update CI to MoonBit `0.10.19+bee578715`, migrate deprecated derive syntax
  while retaining existing trait methods, and use the current string-view API
  in test infrastructure. Full-workspace checks retain `--deny-warn`. Use the
  controlled MoonBit child for allowed-process policy checks on every platform,
  and handle mixed Windows separators when reporting Typst dependencies.
- Keep the sort spill regression's full input, output and cleanup assertions;
  allow 30 seconds for the child to finish within the existing 60-second case
  deadline. Windows passed at 14.27 seconds in PR validation but exceeded the
  former 15-second inner wait on the first main run. This is test scheduling
  headroom, not a product performance result. Published watch tests now stop
  the console group, await stream EOF and verify Windows working-directory
  release; the initial direct-wrapper cancellation failed cleanup and was not
  counted as acceptance.

## 2026-11-03

Development; no publication.

- Close the 213 finite catalog/primary-operation definition gaps with 224
  additional cases and stronger retained assertions. Review the 44 partial
  facets against current typed observations, including streaming, deadlines,
  retries, request bodies, file effects, metadata and child cleanup.
- Reject unresolved finite obligations, incomplete execution stages and stale
  evidence during acceptance. Preserve existing corpus inputs, product APIs,
  package versions and independent published expectations. Zero finite gaps
  does not establish exhaustive semantics or full upstream parity.
- Local macOS validation passes 1,800 Wasm package tests, 204 Native tool tests
  and 2,498 functional checks, with zero failures and 21 platform exclusions.
  All 865 reviewed claims satisfy their applicable requirements; nine retain
  excluded platform bindings. Required three-platform CI remains separate.

## 2026-11-01

Development and publication.

- Development: unify test orchestration under `tests/run.mbtx`, separate current
  cases, release policy, finite coverage review and generated definitions, and
  move specialized assertions out of the generic harness. Split network,
  permission and resource tools by responsibility; retire overlay manifests,
  duplicate current indexes, backend parameters and old entry paths.
- Development: check every standalone script and generated index in CI. Keep
  run-bound coverage evidence outside committed definitions and preserve
  independent published coordinates and expected-case bytes.

- Publish core 0.9.1 and 26 changed command versions from `c5c016c` after
  [three-platform source CI](https://github.com/moonbit-community/cmd/actions/runs/41294367461).
  Verify all 27 uploads and registry builds; retain 53 command coordinates and
  keep timeout local-only. Updated commands select core 0.9.1.
- Exact-version MoonX acceptance covers all 79 published commands. Local macOS
  passes 2,338 checks with 21 skips; [published CI](https://github.com/moonbit-community/cmd/actions/runs/41295557751)
  passes Linux 2,345/18, macOS 2,338/21 and Windows 2,183/176 (passes/skips),
  all with zero failures. Linux includes 1,553 pinned differential results.
  Promote the independent latest snapshot; these are scoped correctness results.

- Improve byte encoding, numbering, comparison, sequence output, inflate, JSON
  framing, merge consumers, tail, patch, sort and find while retaining their
  specialized failure and fallback contracts.
- Repair rm trailing-separator symlink protection and exact decimal sort keys.
  Stream find/xargs batches, reuse child slots as they finish, distinguish
  launch failures from child exit codes, and await owned children. Release
  discarded tail storage and report both move and backup-recovery failures.
- Stream base32 encoding and adapt rg counting to actual progress, replay and
  record lifetime. Reuse cp preflight/copy logic and remove unreachable branches.
  Add real workloads for previously uncovered ln/test artifacts.
- At `c4ea779`, local validation passes 1,800 Wasm package tests, 198 Native
  test-tool tests and 2,274 CLI checks, with 21 platform skips. Required
  [three-platform CI](https://github.com/moonbit-community/cmd/actions/runs/41277371739)
  passes. Cumulative local timing qualifies 165/171 rows, including all base32,
  rg and cp rows; wc/fmt exact-comparison failures and cat/xargs instability
  keep the full performance gate failed.
- Consolidate ADRs into current decisions and this changelog into dated
  summaries. Add topic-based performance documentation for call paths,
  invariants, resource costs, fallbacks and useful rejected approaches.

## 2026-10-31

Development; no publication.

- Consolidate timing into one schema-3 inventory of complete, hash-pinned genuine
  sources. Retire generated-size timing and command-specific pipelines; retain
  exact assertions, selectable aliases and failed/incomplete windows.
- Bind finite claims to actual scenario receipts and immutable Linux oracle
  routes; separate test-tool platform expectations from Wasm product behavior.
- Adopt sed byte-prefilter/buffered-output work and csplit page/index improvements.
  Packed Huffman/CRC combinations and other unsuccessful trials remain excluded;
  selected gains do not establish complete performance acceptance.
- Correct the invalid mixed-security-context Darwin mkdir comparison, then fix
  the separately reproduced symbolic sticky-bit creation difference. Preserve
  the correction, platform-specific assertions and frozen published expectations.
  Repair repeated-record diff alignment without weakening expected results.

## 2026-10-30

Publication, followed by separate development work.

- Publish core 0.9.0 and 43 command packages from `4ca0e4d`: 42 updates and
  the first rg 0.1.0 release. Verify all 44 uploads/builds; 36 command coordinates
  stay unchanged, giving 79 published commands. Timeout remains local-only.
- Required [source CI](https://github.com/moonbit-community/cmd/actions/runs/40984331217)
  and [published acceptance](https://github.com/moonbit-community/cmd/actions/runs/40986324873)
  pass. Linux/macOS/Windows record 2,369/2,180/2,049 checks and 16/19/150 skips,
  with zero failures; Linux includes 1,531 pinned differential results. Local
  exact-version acceptance passes 2,180 checks with 19 skips. These results do
  not establish full upstream parity or formal performance acceptance.
- Consolidate shared contracts and command adapters, remove unused rg layers
  and HTTP forwarding, and enforce private driver ownership. Keep core API
  trial proposals unadopted and historical release archives recoverable in Git.
- Subsequent development strengthens independent contracts, typed observations,
  proof joins and genuine-source workloads; repairs jq grouping/sorting,
  sh stdin-option parsing and nl padding. These changes and their local checks
  do not broaden the earlier publication's acceptance.

## 2026-10-29

Development; no publication.

- Improve rg policy selection, bounded Boolean counting, probe replay, plan/cache
  reuse, deferred tables, read-ahead and matched-record output.
- Preserve dialect and fallback boundaries. Selected measurements pass, while
  incomplete or unstable full selections remain unqualified.

## 2026-10-28

Development; no publication.

- Consolidate catalog/adapters and filesystem traversal; keep rg command policy
  private to driver and prevent lower-layer reverse imports.
- Move large corpora and equivalent CLI cases into shared fixtures/registries,
  preserving package-private tests and making missing fixtures fail.
- Improve progressive search reads and output batching. Retain failed full
  performance selections and rejected wrapper-removal trials in history.

## 2026-10-27

- Publish documentation/metadata updates for all 78 released commands using
  existing core 0.8.2. Rg and timeout remain unpublished.
  [Published acceptance](https://github.com/moonbit-community/cmd/actions/runs/40432031612)
  passes all three hosts with zero failures.
- Integrate performance PR #60 with the explicit maintainer exception for
  unresolved repeatability; [actual-main checks](https://github.com/moonbit-community/cmd/actions/runs/40406545144)
  pass. The resource stability failure remains unresolved.
- Continue unpublished byte/buffer/temp-I/O, adaptive matching and long-record
  work. These later changes do not update released coordinates or establish
  formal performance acceptance.

## 2026-10-26

- Move required CI to Wasm products on Linux/macOS/Windows and Native test tools.
  Share workspace/MoonX assertions, bound execution and require cleanup.
  Retire daily schedules, Native product pairing, change audits and sealing;
  resource and published acceptance workflows remain manual.
- Verify all 78 published coordinates in
  [run 40270955851](https://github.com/moonbit-community/cmd/actions/runs/40270955851).
  This validation uploads no packages.
- Integrate unpublished rg 0.1.0 through PR #58 with pinned algorithms, public
  async I/O and direct-child regressions; [actual-main CI](https://github.com/moonbit-community/cmd/actions/runs/40307223749)
  passes. Compression, identity, terminal, PCRE2, mmap and parallel limits remain.

## 2026-10-25

- Add stable/merge/seeded-random sort, exact fixed-ABI formatting, paragraph/tab
  controls and selected command options. Stream rev, index csplit/column on disk,
  spool tac and bound sort runs/fan-in; these budgets are not RSS caps.
- Publish core 0.8.0 and 76 changed command versions; curl/wget retain 0.2.3.
  Subsequently publish core 0.8.1, column/rev/tac 0.1.4, csplit/diff 0.2.1,
  split 0.1.3 and sort 0.2.3 after PR #56 checks. The other 71 versions and
  existing dependency declarations stay unchanged in that follow-up.
- Final local exact-MoonX validation covers all 78 commands: 2,135 cases,
  22 skips and zero failures. It does not establish new cross-platform or
  formal direct-Wasm performance acceptance.

## 2026-10-24

- Add pure DEFLATE cost-based encoding and Reader gzip decoding with preserved
  error prefixes. GNU roundtrips/selected size checks do not imply byte identity
  or performance acceptance.
- Expand BRE/ERE, capture handling, streaming grep and sed execution; retain
  grammar and non-C-locale limits.
- Reuse copy/scanner buffers, specialize wc counters and cache external-sort
  keys. Add diff reconstruction/directory modes, patch offset/fuzz and selected
  C-byte text options; unsafe existing patch replacement still rejects.

## 2026-10-23

- Fix Docker oracle cancellation ownership and fail uncertain cleanup.
  Actual-main C0 passes; the earlier timeout cause remains unconfirmed.
- Harden the then-current change-coverage mechanism, subsequently retired by
  the 2026-10-26 CI decision.

## 2026-10-20

- Publish core 0.7.0 and curl/mv/wget 0.2.3 with async 0.22.5; retain the other
  75 coordinates. Add explicit HTTP framing, transfer profiles and sink lifetime.
- Retain Windows Wasm link-move/backup rejections; the Native fix is insufficient.
  [Published acceptance](https://github.com/moonbit-community/cmd/actions/runs/39409393072)
  passes on three hosts with pinned Linux comparison for the selected 95 cases.

## 2026-10-18

- Publish core 0.6.0 and 78 metadata patch versions with shared help/version
  behavior. [Published acceptance](https://github.com/moonbit-community/cmd/actions/runs/39045905149)
  passes on three hosts; its original closed-stdin captures do not prove unread
  live input.
- Repair test lifecycle ownership, startup, listener observation, historical
  expectation separation and failure reporting.

## 2026-10-12

- Audit all 79 then-local command READMEs and metadata paths with Native/Wasm
  probes. Keep published coordinates and older expectations separate.

## 2026-10-11

- Publish core 0.3.0 and sixteen new 0.1.0 commands: csplit, diff, expr, fmt,
  fold, gunzip, gzip, hexdump, md5sum, od, patch, sed, sha1sum, sha512sum,
  split and zcat, retaining explicit filesystem/algorithm boundaries.
- Publish core 0.4.0 and column/date/strings/which 0.1.0, bringing publication to
  78 commands. Follow with core 0.5.0 and affected patches for semantic repairs,
  retaining unchanged coordinates.
- Complete the selected 841-case fidelity release with
  [three-platform MoonX acceptance](https://github.com/moonbit-community/cmd/actions/runs/38140928875)
  and Linux comparison. Timestamp cases run serially; the earlier atime cause
  remains unconfirmed.

## 2026-10-10

- Implement the second pure MoonBit command batch and shared checksum, byte-regex
  and gzip components. Retain explicit patch inode/mode replacement boundaries.

## 2026-09-27

- Publish 0.1.1 for base32, cksum, expand, mktemp, realpath, rev, tac, tree,
  unexpand, unlink and yes after three-platform checks and exact-MoonX acceptance.

## 2026-09-26

- Publish those eleven commands at 0.1.0, bringing the inventory to 58.
  Keep core 0.2.0 and unchanged commands. Record async 0.22.4 metadata,
  process and terminal boundaries.

## 2026-09-21

- Publish core 0.2.0 and 47 command versions after three-platform source checks,
  exact-MoonX acceptance and pinned Linux comparison.
- Consolidate the shared testkit and migrate 240 legacy invocations to JSON
  contracts, retaining unsafe filesystem operations as tested rejections.

## 2026-09-20

- Add persistent pipe shell sessions, concurrent make scheduling, complete
  environment inheritance, Basic authentication and cookies.
- Repair stream/JSON/filesystem behavior while retaining identity, mode,
  timestamp, process-group, exec and terminal boundaries. Evidence is local
  development validation before the following publication.

## 2026-09-19

- Audit published MoonX behavior, separating semantic defects, missing public
  APIs and unsupported profiles; use observations for subsequent regressions.

## 2026-09-06

- Repair descending seq, sh diagnostics and jqlog terminal newlines. Cover
  echo/false/jqlog/seq/sleep/true 0.1.5 and build the pure MoonBit exact-version
  release runner with shared fixtures, effect assertions and failure reporting.
- Publish compatible sh 0.1.7 after correcting the sh -s positional expectation;
  final cross-platform and pinned-oracle run 34015767486 passes. Version 0.1.6
  is not promoted. Timeout stays outside the 47-command published manifest.

## 2026-09-05

- Deliver JSON, make/xxd, filesystem and command-local compatibility subsets
  with explicit API limits; expand the then-current manifest to 48 commands
  and 176 semantic cases.
- Consolidate nine ADRs, correct pinned-oracle edge cases and remove stray
  duplicate interface artifacts. Historical Native/Wasm three-platform
  [CI](https://github.com/moonbit-community/cmd/actions/runs/33964497821) passes.

## 2026-09-04

- Deliver HTTP, text/environment, find/xargs and shell compatibility slices in
  pure MoonBit; unify support records, oracle expectations and host policy tests.

## 2026-09-03

- Establish measured Wasm command support, stream/binary/error cleanup and
  descriptor-follow tail behavior, retaining explicit support boundaries.

## 2026-09-02

- Add pinned Docker upstream comparison and distinguish observed compatibility,
  implementation boundaries and validation scope.

## 2026-08-26—2026-08-30

- Establish publishable command modules, shared core and command inventory.
  Add initial read/filesystem/restricted commands with host-owned authorization;
  timeout remains local-only.
