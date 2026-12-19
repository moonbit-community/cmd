# Streams and Record Storage

## Read once, process available records synchronously

[RecordReader](../../core/stream/records.mbt) requests up to 1 MiB of immutable
bytes, finds complete records and returns a batch. Records wholly within a
chunk are views; a record spanning reads uses an owned accumulation buffer.
`RecordBatch::each_while` continues synchronously until exhaustion or an output
boundary. [LineScanner](../../core/stream/stream.mbt) uses the same mechanism
with 64 KiB reads and an owned-record interface.

This removes per-record I/O scheduling and unnecessary copies. Retaining a small
view can retain its whole backing chunk, and the longest record can still grow
without a fixed bound. EOF emits a nonempty unterminated tail once; a read error
does not manufacture a final record. Borrowed mutable spans have a shorter
lifetime than these immutable views and cannot survive an async refill.

## Output admission and failure

[BlockWriter](../../core/stream/output.mbt) owns a fixed buffer, in-flight state
and a failed state. A synchronous admission either accepts the complete event
or changes nothing. The command retains a declined record until the async
write completes, then updates its own numbering, uniqueness or selection state.
Draining consumes pending bytes before writing, so cleanup cannot replay a
partially accepted write. Commands still choose when output must become visible.

Slices and byte views share one synchronous admission check and copy into
private storage. Large writes borrow the caller's bytes until completion.
Both a pending write and a forwarded binary flush exclude reentrant writes.
Success restores readiness. Error or cancellation leaves the writer failed,
so a second flush never calls the destination again.

Od and hexdump retain separate input loops and synchronously feed views of their
read buffers into command-owned row state. The rendered string owns its output
before the next awaited write or refill. Xxd and transfer output copy directly
into owned `Bytes` when ownership is needed, without an intermediate array copy.
Read bounds follow the allocated buffer's length. These source changes do not
by themselves establish a measured speedup or reduced peak RSS.

| Consumer | Work kept synchronous | Boundary that remains command-owned |
| --- | --- | --- |
| [nl](../../commands/nl/internal/driver/numbering.mbt) | Cached record admission and coalesced number/record output | Sections, blank groups, number advancement and empty-input allocation |
| [sed](../../commands/sed/internal/driver/execute.mbt) | Cached records, address-free selection and coalesced output | Flush before external input, completion or a later script error; n/N and append ordering |
| [join](../../commands/join/internal/driver/main.mbt) | Complete joined-record output in `write_joined` | Duplicate-key products, unpaired records and separators |
| [comm](../../commands/comm/internal/driver/merge.mbt) | Merge already available immutable records until I/O is needed | Ordering diagnostics, column selection and ownership across refills |
| [rg](search.md) / grep | Complete record or span admission | Match accounting, context, early stop and explicit line buffering |

Coalescing can allocate one extra record-sized buffer. Removing that allocation
is not automatically faster: the recorded separate-fragment sed trial regressed
and was restored. A future change must preserve the same visibility and failed-
write assertions and qualify both hit and miss workloads.

## Display columns and quoting

[TabStops](../../core/textwidth/tabs.mbt) validates ascending columns once.
A binary search finds the first stop strictly beyond the current column in
O(log n) time with O(1) scratch space. Backspaces and line resets need no
cursor repair. A periodic grid or a position beyond the last explicit stop
takes constant time. The final addition checks the remaining signed 64-bit
range before advancing. [Tab tests](../../core/textwidth/tabs_test.mbt)

[Decoder](../../core/textwidth/decoder.mbt) borrows the input except at a split
UTF-8 scalar. At most three bytes carry over. A rejected prefix emits each
pending byte separately and leaves the new chunk available for decoding.
[Decoder tests](../../core/textwidth/decoder_test.mbt)

[Shell quoting](../../core/quoting/shell.mbt) chooses the outer quotes before
writing. An apostrophe can favor double quotes until a later character rules
them out. Unquoted string arguments reuse the original string. Both shell and
[C-style quoting](../../core/quoting/style.mbt) copy printable spans together
and escape nonprinting units byte by byte. Time is linear in the input size.
[Shell tests](../../core/quoting/shell_test.mbt) · [Style tests](../../core/quoting/style_test.mbt)

## Printable strings in byte, fixed-width and UTF-8 input

For byte encodings, `strings` sends contiguous printable spans to the writer directly. For 16-bit and 32-bit input it tests each code unit in the selected byte order. An accepted unit advances by its width. A rejected unit terminates the run and advances by one byte, so the next run can begin at a different alignment. At most three undecoded bytes span successive input chunks. The scanner retains printable characters until it reaches the requested minimum, then emits the run incrementally. It computes displayed offsets from positions in the original byte stream. Runtime is linear in the number of input bytes, with memory bounded by the minimum length and one input chunk. [Scanner](../../commands/strings/internal/extract/scanner.mbt) · [Boundary tests](../../commands/strings/internal/extract/scanner_wbtest.mbt)

Unicode modes validate the byte structure and count each complete multibyte sequence once. A truncated prefix stays in a carry buffer of at most three bytes. Rendering groups adjacent characters within each chunk. Binutils 2.44 reports stream offsets with an unsigned 32-bit read count and replays the first noncontinuation byte after a malformed prefix. The scanner tracks the last accepted run’s read position to reproduce those offsets. [Unicode scanner](../../commands/strings/internal/extract/unicode.mbt)

## Tail suffix retention

[TailWindow](../../commands/tail/internal/driver/window.mbt) stores immutable chunks in a deque,
with a start offset and delimiter count. Byte mode removes the excess prefix;
line mode also reserves a selected slot for an unfinished final record. Boundary
search starts from the side requiring fewer delimiter crossings, avoiding a
near-full rescan for a small suffix. Output visits retained spans without joining
them into another full copy.

Discarding a deque entry first clears its backing reference because vacated
slots otherwise retain storage. Payload follows the selected suffix plus at
most one partially retained backing chunk; a selected long line is unbounded.
Regular-file stdin cannot acquire a seek implementation through the current
public Reader interface. Keep named-file seeking distinct from streaming input.

The first repaired suffix loop passed correctness but regressed timing because
it scanned from the wrong end. Its replacement and the accepted small local
cost are recorded in [ADR-0003](../adr/0003-streams.md#known-limits-and-tradeoffs).
Use the `real-tail-*` rows and private window/lifetime regressions together.

## Binary dump rows

[Rows](../../core/dump/rows.mbt) applies the skip and byte limit once per
chunk for `od` and `hexdump`. Full rows borrow immutable input. Only a row
crossing a read boundary needs assembly. The reader retains one previous row
to identify duplicates and emits a single marker per run. A partial final
row always goes to the formatter. Work is linear in input and formatted output.
[od boundaries](../../commands/od/internal/driver/format_wbtest.mbt) ·
[hexdump duplicates](../../commands/hexdump/internal/driver/format_wbtest.mbt)

[xxd](../../commands/xxd/internal/driver/format.mbt) folds only full zero rows.
It tracks the run length up to four and reconstructs deferred rows from their
offsets. The last zero row is visible at EOF.

## Indexed temporary storage

| Owner | Algorithm and storage | Important limit |
| --- | --- | --- |
| [csplit](../../commands/csplit/internal/driver/snapshot.mbt) | One data snapshot and signed 64-bit line offsets; synchronous newline/index-page encoding and cached record matching | Disk holds input plus eight bytes per boundary; bounded pages do not bound the longest regex record or cleanup paths |
| [column](../../commands/column/internal/driver/spool.mbt) | Snapshot displayed records once, retain widths and bounded data/index pages | Longest record and width state remain; field-plan caches are admitted only when their bounded cost is worthwhile |
| [tac](../../commands/tac/internal/driver/reverse_fixed.mbt) | Reverse fixed-separator scans in 64 KiB blocks with overlap; spool nonseekable input first | Regex reversal still retains contiguous input and has signed 32-bit matcher indices |
| [sort](ordering.md) | Accounted runs and bounded merge fan-in | Active oversized records and runtime storage remain outside the budget |
| [split](../../commands/split/) | Direct streaming where layout permits; owned spools for total-dependent or long-pending layouts | Round-robin path state and filter sessions grow with visited pieces |

When a narrow `column` table needs resizing, a pass over the snapshot collects
per-column width sums and squared sums. The renderer balances columns using
their observed spread and the space available. It retains a byte view for
each unfinished cell and resumes padding or wrapped data within the output
batch. [Width calculation](../../commands/column/internal/layout/sizing.mbt) · [Row output](../../commands/column/internal/layout/row.mbt)

For `column --tree`, an index maps each parent ID to the rows that refer to it.
Parent candidates are visited in input order. Before moving an existing subtree,
the index checks the candidate's ancestor chain for a cycle. The index stores
the keys and a linear number of row links. Text output also retains one cell
width per row for each visible tree column. An iterative depth-first walk
reads cell data from the snapshot in display order. Duplicate IDs can require
multiple candidate matches per row. [Tree index](../../commands/column/internal/layout/tree.mbt) · [Deep-tree regression](../../commands/column/internal/layout/tree_wbtest.mbt)

Csplit searches cached records using byte views and assembles a contiguous
record only when it spans data pages. Both paths use the same regex address
test. Backreferences require acceptance without selecting output captures.
Negative offsets still need the snapshot.

Temporary ownership and cleanup live in [core/tempio](../../core/tempio/).
Spool setup, output creation, completed pieces and failure cleanup have distinct
effects; a generic rollback policy would be incorrect. Csplit removes owned
pieces unless `-k`; split retains completed pieces. Close handles before removal
and preserve cleanup-only failures.

## Verification routes

Use `bounded-output`, `nl-record-output`, `sed-record-output`,
`csplit-page-processing`, `column-table-plans` and `tac-spool` in
[protection.json](../../tests/benchmark/protection.json). Test fragmented and
unterminated records, exact cache/page boundaries, producer waiting for output,
failed writes, later read errors and cancellation. Keep ordinary and longest-
record workloads separate; counted allocations do not establish peak RSS.
