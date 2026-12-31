# cli/core

Shared MoonBit libraries for command parsing, byte streams, filesystem access,
HTTP transport and command-language execution.

Import the packages you need from `cli/core`. For opaque types in the
generated interfaces, use the package's constructors, such as
`@bytesearch.ByteSetFinder::new(members)`. This module has no executable
entry point. For runnable commands, see the [command index](../README.mbt.md#features).

## Usage

Import `cli/core/args` in `moon.pkg` to parse command arguments.
The original `cli/core/cli` import remains valid. Both paths expose the same
option, result and error types. A declared short option occupies one Unicode
character, including when its spelling spans two UTF-16 code units.

```moonbit
let options = [@args.flag("verbose", short='v'), @args.option("output", short='o')]
let parsed = @args.parse(["-v", "-o", "result.txt", "input.txt"], options[:])
assert_eq(parsed.last_value("output"), Some("result.txt"))
assert_eq(parsed.operands, ["input.txt"])
```

Use `@args.option_diagnostic(command, error)` for errors from `@args.parse`.
It includes the option spelling and points unknown options to `command --help`.
Write the returned text to stderr and choose the exit status in the driver.
For a custom parser, `@args.with_help_hint(command, message)` appends the same
guidance to an unknown-option message before its final newline.

Use `ParsedArgs::ordered_options` to pair options with their values in
command-line order. GNU scanning can require an exact spelling for project
aliases while accepting abbreviated GNU options. `gnu_choice` groups aliases
in diagnostics and resolves unambiguous value abbreviations.

Pass option names in `nonempty_attached` to reject `--option=` while keeping
`--option ''` available to the command. The optional `on_operand` callback
receives each operand and the count of preceding option occurrences. The
[tar command](../commands/tar/README.md) uses that position to apply recursion
settings to each requested member.

A typed catch can match `CliError(kind~, option~, message~)` directly. When
catching a general `Error`, qualify it as `@args.CliError::CliError`.

## Packages

Follow the package links for generated signatures or the HTTP transport guide.

| Package | Purpose |
| --- | --- |
| [`args`](args/pkg.generated.mbti), [`cli`](cli/pkg.generated.mbti) | Parse options and report structured argument errors. GNU scanning supports aliases, abbreviations, short clusters and attached or separate values. |
| [`stream`](stream/pkg.generated.mbti), [`tempio`](tempio/pkg.generated.mbti) | Bounded binary reads, record scanning, buffered output and exclusive temporary directories. Cleanup rejects replacements when a stable file identity is available. Callers must control the parent until cleanup completes. |
| [`bytesearch`](bytesearch/pkg.generated.mbti), [`bytere`](bytere/pkg.generated.mbti) | Byte searching and C-byte/UTF-8 regex matching. `compile` and `compile_posix` accept byte literals (U+0000–U+00FF), including escapes. Use `argument` for UTF-8 bytes or `compile_utf8` for Unicode scalars. `Pattern::find_spans` returns match and capture byte ranges. Whole-string predicates support GNU findutils regex dialects. |
| [`compare`](compare/pkg.generated.mbti), [`filevercmp`](filevercmp/pkg.generated.mbti) | Compare input streams, check record order and compare filenames in GNU version order. |
| [`basenc`](basenc/pkg.generated.mbti) | Shared file selection, decode mode and wrapping for Base32 and Base64. |
| [`dump`](dump/pkg.generated.mbti) | Byte counts, partial rows and duplicate suppression across binary input files. |
| [`dir`](dir/pkg.generated.mbti) | Directory-only removal on Native and Wasm. A file at the same path is an error. |
| [`fsops`](fsops/pkg.generated.mbti), [`fswalk`](fswalk/pkg.generated.mbti), [`platform`](platform/pkg.generated.mbti) | Filesystem operations, directory traversal, filename patterns from arguments or byte streams, and host capabilities. Empty pattern-list filenames report a missing file on every platform. |
| [`filemode`](filemode/pkg.generated.mbti) | Octal and symbolic permissions. `parse` checks independence from existing permissions across at most eight representative modes. `creation` applies clauses to the supplied initial bits (zero by default) and records which bits they affect. |
| [`pathresolve`](pathresolve/pkg.generated.mbti) | Physical and lexical canonicalization. `AllButLast` allows a missing leaf even with trailing separators. Existing entries followed by separators must be directories in this mode. |
| [`archivefs`](archivefs/pkg.generated.mbti) | Bounded regular-file and directory collection, ZIP directory reads and archive extraction. |
| [`zip_glob`](zip_glob/pkg.generated.mbti) | Info-ZIP member patterns for selection and unmatched-pattern diagnostics. |
| [`blocksize`](blocksize/pkg.generated.mbti) | Parse GNU block units and signed byte thresholds, then round and format unsigned 64-bit counts. |
| [`textwidth`](textwidth/pkg.generated.mbti) | Incremental UTF-8 decoding, scalar cell widths, horizontal blanks and tab-stop lists. |
| [`numfmt`](numfmt/pkg.generated.mbti), [`quoting`](quoting/pkg.generated.mbti) | Numeric parsing/formatting and byte/path quoting. |
| [`checksum`](checksum/pkg.generated.mbti), [`checksum/cli`](checksum/cli/pkg.generated.mbti) | Digest algorithms and shared checksum command handling. |
| [`gzipops`](gzipops/pkg.generated.mbti), [`gzipops/cli`](gzipops/cli/pkg.generated.mbti) | Gzip streams and shared codec command handling. |
| [netops](netops/README.md) | HTTP transport over standard async TCP and TLS, response framing and range validation, URL, IDNA and public-suffix mechanisms. |
| [`epoch`](epoch/pkg.generated.mbti), [`time_zone`](time_zone/pkg.generated.mbti) | Decimal Unix timestamps, TZif and POSIX conversion, rejection of missing or ambiguous local times, Gregorian and ISO week fields across year zero, and fractional seconds with `%N`, `%3N` or another numeric width. |
| [`process`](process/pkg.generated.mbti), [`shell`](shell/pkg.generated.mbti) | Standard async child processes, redirection and the supported shell language. |
| [`terminal`](terminal/pkg.generated.mbti) | Read compiled terminfo entries, classify standard descriptors and decode color palettes. |
| [`mountinfo`](mountinfo/pkg.generated.mbti), [`procfs`](procfs/pkg.generated.mbti) | Read Linux mount, descriptor, account and process information. |

### Streams and search

For standard async I/O, use `stream.ChunkReader` for bounded reads and the
`from_binary` constructors on `RecordReader`, `LineScanner` and `BlockWriter`.
Pass a positive `max_len` to `ChunkReader::read` to limit consumption.
`stream.sink` adapts an asynchronous byte consumer to a binary writer.
Record views retain their bytes across subsequent reads. A failed write or
forwarded flush stops further writes. Cleanup can safely call `flush` again.

`bytesearch.Teddy::new` snapshots mutable literals in priority order.
Use `Teddy::from_bytes` for byte strings. Both accept 1 to 64 nonempty literals.

`compare` opens two inputs for the duration of a comparison and shares
order checking between `comm` and `join`. In `filevercmp`, numeric runs
with different leading zeros can compare equal.

### Files and paths

`platform.windows_root` returns a borrowed drive, device or UNC root without
normalizing the remaining components. `pathresolve.relative_path` reports
`ResolveError` if a relative path needs an unavailable working directory.

`pathresolve.missing_reason` distinguishes a missing path from a regular-file
ancestor when Windows reports a failed path lookup.

The `fswalk` package supports case-sensitive and case-insensitive filename
exclusions in the same pattern set. Literal names and wildcard patterns use the
selected locale profile. Wildcards can also be restricted to individual path
components. Inside brackets, `\-` and `\]` match a literal hyphen and closing
bracket.

`fswalk.Exclusions.read_file` reads newline-delimited exclusion patterns from a
file or standard input. Use `read_patterns` with an existing binary reader.
Callers can enable literal matching, case folding and wildcard matching across
path separators for each input.

`fsops` applies copy and move options in command-line order. Copy, move,
link and install use `backup_control` for GNU backup names, abbreviations
and `VERSION_CONTROL`.

`fsops.transfer_operands` verifies explicit target directories and the final
operand of a multi-source transfer. `fsops.transfer_destination_kind` follows a
directory link when a two-operand command can enter the target. Copy and install
use `fsops.distinct_entries` to distinguish separate hard links from two
spellings of the same entry. Source slash stripping preserves filesystem roots.
`fsops.path_in` preserves parent components for filesystem lookup.
`fsops.open_output` requests POSIX mode `0666` by default.

Before replacing a file, `fsops.output_identity` follows links to identify an
existing output. `fsops.backup_destination` can check the selected replacement
path before renaming. It treats empty or multi-component suffixes as `~` and
detaches a distinct POSIX hard link when the backup already has the same
identity.

`fsops.restore_backup` requires a vacant destination. `fsops.recovery_error`
reports both failures if recovery also fails. Use `fsops.select_backup` to
choose a name for a copy while leaving the input in place. Honor its `replace`
field when installing the copy.

`fsops.remove_file_if_exists` cleans up incomplete files, accepts missing paths
and refuses directories. Use `dir.remove` for directories.

### Archives

The `archivefs` package can enumerate portable input paths in sorted or
filesystem order without reading their contents. Each operand can set recursion
and exclude entries before traversal. The package can extract regular files by
basename and report which outputs it created. It validates the original member
paths before writing.

`archivefs.collect` accepts a source check for each regular input, including
files reached through recursive traversal.

Archive collection can preserve relative source spellings and report missing
operands individually. In that mode, repeated references to one regular-file
path produce a hard-link member pointing to its first archived name. Pass
`hard_dereference=true` to read and store each occurrence independently.

`archivefs.collect` can resolve each operand in its own source directory while
preserving its archive name. Callers can retain filesystem order or sort each
sibling group before descending. The optional `on_operand` callback receives the
number of entries already collected so diagnostics can precede the corresponding
archive member. The optional `on_mtime` callback receives source modification
times in Unix seconds in member order, including directories and repeated names.

The optional `inspect_directory` callback can keep all children, select one
child, keep an empty directory entry or omit the directory. Omitted directories
and unselected siblings require no directory enumeration.

`zip_glob` credits the first matching operand. With `stop_dirs=true`, `*` and
`?` stop at `/`, while `**` can match across directories.

`archivefs.ExtractionPlan` checks selected member names and conflicts before
extraction. Callers can register members under different destination prefixes,
then write the validated files and directories in archive order. The plan
retains directory components and a file payload only for regular files.
Comparisons and optional backups stream from disk. Replacement stages complete
files beside the destination. Failed or cancelled new writes remove the
incomplete file. Callers must control the destination tree.

Archive extraction requires a caller-controlled destination tree. Another
process must not rename or replace a parent between the directory check and
file creation. A filesystem error can leave earlier extracted files in place.

### Numbers and display

The `numfmt` package parses decimal and hexadecimal prefixes, decodes binary
values and formats them at a selected precision. `Value::round` rounds an exact
binary value to the nearest representable value in a profile, breaking ties
toward an even significand.

`epoch.parse` parses signed decimal seconds with a dot or comma and rounds down
to nanosecond precision. `date` and `find` share this conversion.

The `textwidth` decoder returns each invalid byte separately and keeps an
incomplete UTF-8 prefix until more input or EOF. `TabStops.next` accepts
nonnegative display columns in any order.
[Display columns and quoting](../docs/performance/streams.md#display-columns-and-quoting)
covers lookup and byte handling.

The `quoting` package renders GNU file name styles from byte views. Callers can
select the locale profile and additional bytes to quote. Literal and shell
output can preserve non-UTF-8 bytes.

The `terminal` package decodes control characters, octal bytes, hexadecimal
bytes and escaped separators in GNU terminal palettes shared by `ls` and `diff`.
Components without escapes are copied directly from the input.

### Host and process operations

The `mountinfo` package reads Linux descriptor and mount metadata. It verifies a
descriptor's identity before and after reading its inode and mount ID. A mount
table resolves the ID to a filesystem type and device number. Each successful
refresh replaces the device map and root type together. Physical links and
special files use their parent mount and have no inode available.

The `procfs` package reads kernel fields and process IDs from Linux procfs.
Current and named lookups use the first valid local record for a decimal ID when
NSS gives local files precedence. Supplementary membership for named users
requires an authoritative local source.

The `terminal` package handles the immediate ncurses `-V` option, reads compiled
ncurses directory entries and classifies POSIX standard descriptors redirected
to files, pipes or sockets. A terminal type consumes its entire value even when
it starts with a dash. Use `is_string_capability` to decide whether a query
takes parameters. The `dl` template accepts a line count and `dl1` deletes one
line.

The terminal package can synchronize regular-file standard output on Linux and
macOS. It preserves the inherited file position and leaves pipes and sockets
open.

`process.argument_bytes` counts UTF-8 bytes including the trailing NUL.
`arguments_bytes` sums the same cost across an argument list.

On Windows, `process.run` suppresses console creation by default. Pass
`no_console_window=false` when a child needs to inherit its parent's console.

`shell.Session::run` evaluates the remaining source through EOF and returns the
exit status. For incremental input, use `feed` and `finish`. Subshells copy the
active option flags. Use `last_signal` to distinguish a signal from an explicit
numeric exit.

### Checksums

The checksum command adapter selects the default untagged record marker for
the host and hashes the original input bytes. A manifest reader keeps its
width and filename layout across lists in the same invocation.

The checksum and gzip codecs accept standard binary readers and writers. SHA-1 streams through
`cc06b/mooncry`. The checksum and gzip packages share `justjavac/crc32`
for IEEE CRC-32. The POSIX checksum also folds the byte count into its result.
The `cksum` adapter reports these software backends on stderr with `--debug`.

`checksum.digest_reader` borrows the reader and returns the digest and byte count.
`Digest::supports_bits` accepts 224, 256, 384 or 512 for SHA2 and SHA3. Other
algorithms allow positive whole-byte lengths up to their default width.
BLAKE2b uses the requested size during hashing. Shorter fixed digests return
the corresponding prefix. Invalid widths raise `Failure` before input is consumed.

### Gzip streams

`gzipops/cli` shares stream handling and exit status across `gzip`, `gunzip` and
`zcat`. The command name selects the default operation and output destination.

The gzip encoder accepts an original filename, a 32-bit modification time and
the gzip operating-system byte for each member. Its optional callback receives
the final byte counts. `gzipops.decode_report` validates concatenated members,
counts compressed and uncompressed bytes, and reports the last CRC-32 and
trailing data. Callers can inspect headers and bound the raw filename they
request. The terminal package can read a regular stdin timestamp on Linux and
macOS.

The gzip decoder reuses its output buffer and fixed Huffman tables within one
stream. Each member starts with an empty history and its own checksum and size.
The encoder reports sizes only after the writer accepts the complete trailer.

`gzipops.encode` accepts `rsyncable=true` to emit byte-aligned DEFLATE blocks at
positions selected from the input content.

The gzip decoder can copy unrecognized bytes to the output after any complete
gzip members. Its header-issue callback reports the stored and computed header
CRC or the unsupported method and flags. A caller can continue past reserved
flags and header CRC errors.

The gzip codec raises `GzipError` for malformed input and propagates errors
from the supplied reader or writer.

The gzip command driver processes short clusters and unambiguous long options in
argument order. Listing takes precedence over testing and decompression. The
license action emits the reference gzip notice before opening an input.

The driver reads compression levels, rsyncable encoding and synchronous output
from `GZIP` before scanning the command line. Its environment parser skips
invalid options and keeps the original boundaries of option arguments.

### HTTP transport

The `netops` HTTP reader accepts per-command policies for response length and
body-bearing status codes while retaining the original header fields.
`ResponseScope::resumed_range` checks decimal byte positions before appending a
partial response. `netops.ResponseBodyReader` optionally decodes gzip or
zlib-wrapped deflate and limits the incoming byte rate.

See the [network transport guide](netops/README.md) for request and response lifetimes.

## Notes

- Product consumers target MoonX/Wasm and use released public MoonBit APIs.
  Host permissions and unavailable filesystem/process metadata remain explicit
  limits; these libraries do not delegate command implementations to host tools.
- Packages support Wasm only, except `platform`, `dir` and `gzipops`, which also
  support Native for the test runner and benchmark-tool regressions.
- Internal package APIs can differ between releases. Use the interface for your
  selected dependency; command compatibility does not imply a stable internal
  source API.
- For current command support, see the
  [compatibility guide](../docs/compatibility.md). Release history belongs in
  [CHANGELOG](../CHANGELOG.md), and algorithm details in
  [docs/performance](../docs/performance/).
