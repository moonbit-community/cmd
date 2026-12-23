# Ordering and Structured Data

## Sort: prepare once, preserve exact comparisons

The call path is [invocation](../../commands/sort/internal/driver/invocation.mbt) to
[input batching](../../commands/sort/internal/driver/input.mbt),
[key preparation](../../commands/sort/internal/order/keys.mbt),
[comparison](../../commands/sort/internal/order/compare.mbt),
[filename-version ordering shared with `ls`](../../core/filevercmp/compare.mbt),
[external runs](../../commands/sort/internal/driver/external.mbt) and
[output](../../commands/sort/internal/driver/output.mbt).

Input batches admit complete records synchronously. Field boundaries are indexed
once per record and selected ranges are borrowed during preparation. Plain
untransformed byte ordering is chosen once per invocation. Stable ties, reverse
ordering and the first unique representative remain part of comparison/output
state, not shortcuts inferred from a benchmark.

`-n` uses [exact decimal keys](../../commands/sort/internal/decimal/decimal.mbt): sign,
canonical integer digits and fractional digits. Comparison uses sign, integer
length and lexical digits; insignificant zeros do not alter equality. A bounded
integer fast path is exact only within its admitted digit range. General numeric
mode remains separate; arbitrary decimal prefixes must not be narrowed through
Float64.

Prepared explicit numeric fields store canonical digits and private framing in
run records. Memory grows with precision and is included in entry accounting.
Whole-record keys avoid eager prepared-field allocation. Cached run entries
decode synchronously when complete; refill and malformed/truncated frames keep
their error paths. The default accounted budget is 64 MiB with at most sixteen
merge inputs, excluding oversized active records and runtime overhead.

Sorting needs comparison work as well as input/output work; key preparation
reduces repeated parsing without removing comparison complexity. Spill creates
extra sequential I/O passes. Ordinary output consumes inputs before truncating
an existing destination; merge output retains the existing-target refusal.

Earlier broad numeric caches either penalized integer/spill modes or failed
stability. A later explicit-field implementation is adopted with exact decimal
storage; the old Float64 cache proposal is not the current algorithm. Any new
cache must preserve arbitrary precision, stable/unique/check behavior, marker
collisions and all six integer/fractional/spill controls. See the
[historical sort trials](https://github.com/moonbit-community/cmd/blob/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/docs/adr/0003-streams.md#sort-inputcomparison-and-diff-bytescript-pilots-2026-11-01).

The [version comparator](../../core/filevercmp/compare.mbt) locates successive
file suffixes from the end, then compares the stems before using the full names
to resolve ties. It skips leading zeros and compares digit counts before
comparing the digits themselves. Work is linear in the input lengths, with
constant auxiliary space even for [long runs](../../core/filevercmp/compare_test.mbt).

## Binary rounding and decimal output

The [numeric scanner](../../core/numfmt/parse.mbt) reads only the prefix and
removes insignificant zeros before building a big integer. It splits decimal
powers into a power of five and a binary scale. [Rounding](../../core/numfmt/binary.mbt)
checks the leading bit at that scale before shifting. This keeps the cost of
very large written exponents proportional to their digit count when the
result is already out of range.

[Decimal output](../../core/numfmt/decimal.mbt) keeps one exact expansion
per value. Each candidate precision borrows its significant prefix or carries
through trailing nines. The [round-trip search](../../core/numfmt/format.mbt)
reuses the expansion across attempts. Expansion still requires space for the
full decimal digits, especially for subnormals. After expansion each rendering
takes linear time in the retained digits and output length. The
[format tests](../../core/numfmt/format_test.mbt) cover exponent cancellation,
halfway cases and changes of notation after rounding.

## Time zone conversion

The [TZif reader](../../core/time_zone/tzif.mbt) checks block sizes with
64-bit arithmetic and borrows slices of the input. Standard files go straight
to the public loader. A [legacy history](../../core/time_zone/zone.mbt) stores
one fixed zone or deferred error per type. Finding the last transition at or
before an instant takes O(log n) for n transitions. Resolving a local time
tries each offset and checks which ones map back. Zero matches mean a gap
and two distinct matches mean a fold.

[POSIX rules](../../core/time_zone/posix.mbt) use the Gregorian 400-year cycle
to keep adjacent years in range. Only the rule lookup uses a shifted instant.
Signed transition clocks can cross New Year, so lookup includes starts from
two years earlier through the following year. This costs constant time.
[Formatting](../../core/time_zone/format.mbt) appends literal spans and
two-digit fields directly, taking linear time in template and output length.
See the [transition](../../core/time_zone/tzif_wbtest.mbt),
[calendar](../../core/time_zone/zone_wbtest.mbt) and
[format](../../core/time_zone/format_test.mbt) tests.

## Diff and patch: bytes, keys and edit scripts

Pagination scans the rendered patch once and writes slices from its original byte buffer. A page holds 56 body lines. Input form feeds advance the page and can consume the following newline. Deferred file-status messages use memory proportional to their combined length. [Page rendering](../../commands/diff/internal/driver/pagination.mbt) · [Process tests](../../tests/cases/diff.json)

[Diff comparison](../../commands/diff/internal/compare/compare.mbt) separates original records
from comparison keys. Byte equality and delimiter scans avoid text round trips.
Identical outer records can leave the active search domain while retaining
context and absolute hunk positions. Sparse repeated-anchor
[discard rules](../../commands/diff/internal/compare/discard.mbt) precede the Myers search. `--minimal` retains every line for the search. `--horizon-lines` keeps matching lines at both edges available as alignment choices.

The forward and backward searches share two arrays whose total size is proportional to the retained input. A frontier intersection proves the shortest edit path on both sides. After 200 edit steps, `--speed-large-files` can split at a run of at least 20 matching records when the frontier has covered enough distance. The default search can also split when its cost reaches a size-dependent limit of at least 4,096 steps. After either shortcut the search preserves the shortest path on the side already explored and continues on the other side. `--minimal` always searches to an intersection. [Myers search](../../commands/diff/internal/compare/search.mbt) · [Process tests](../../tests/cases/diff.json)

With `-E`, each horizontal run contributes one tab per crossed stop and the remaining spaces to the comparison key. Key size therefore grows with input length even when `--tabsize` is large. Rendering with `-t` expands only the lines selected for output. RCS output emits delete and append counts in forward order. Ed output retains changed ranges and visits them in reverse order so that edits preserve the original line numbers. [Tab handling](../../commands/diff/internal/compare/tabs.mbt) · [Process tests](../../tests/cases/diff.json)

Side-by-side output walks the edit script and indexes the original records on each side. This retains both spellings when comparison ignores case or whitespace. Each field tracks the input cursor and the last printed column, so a backspace can bring clipped text back into view. Rendering takes time proportional to the records inspected and bytes emitted. The output buffer grows with the result. [Column rendering](../../commands/diff/internal/compare/side_by_side.mbt) · [Process tests](../../tests/cases/diff.json)

For `-I`, diff compiles the supplied expressions before reading operands. It tests changed records until it finds a visible line in each group. Context output records each group's position and visibility, then joins groups according to their distance. An ignored group joins a preceding hunk when it falls inside its trailing context. Group storage is linear in the number of contiguous changes. [Line patterns](../../commands/diff/internal/compare/line_pattern.mbt) · [Hunk construction](../../commands/diff/internal/compare/compare.mbt)

For function headings, each hunk scans backward in the original left file and reuses the previous heading when there is no newer match. The search stops at the preceding hunk’s search boundary, so each eligible record is tested at most once. The renderer keeps a view of the selected record. [Header rendering](../../commands/diff/internal/compare/output.mbt)

Merged output compiles its group and line formats once per invocation. Conditional branches use forward jumps, and literals borrow slices of the encoded format. The renderer traverses the same original record ranges as side-by-side output. Runtime depends on the format instructions visited and bytes written. Repeating a line placeholder intentionally repeats that part of the output. [Format parsing](../../commands/diff/internal/compare/format_program.mbt) · [Merge rendering](../../commands/diff/internal/compare/merge_format.mbt)

Bidirectional frontiers and an explicit subdivision stack bound auxiliary
reconstruction storage to O(N+M) records. Inputs, keys and result objects remain
additional allocations, and difficult edit structure still affects work.
Minimum edit count alone does not establish GNU-compatible repeated-record hunk
choice. Blank-only suppression also cannot delete blank records before matching.
[Output](../../commands/diff/internal/compare/output.mbt) appends original bytes while preserving
labels, context and missing-newline markers.

[Patch byte records](../../commands/patch/internal/hunks/bytes.mbt) keep full-source editing in
the byte domain; [hunk application](../../commands/patch/internal/hunks/apply.mbt) retains
offset/fuzz ordering, failed-hunk source regions and later successful hunks.
This avoids repeated conversions, not whole-input retention. Existing-file
mode-preserving replacement remains a filesystem boundary.

## Merge and structured-value paths

| Owner | Current mechanism | Contract that prevents a shortcut |
| --- | --- | --- |
| [comm](../../commands/comm/internal/driver/merge.mbt) | Synchronous merge of available borrowed records | Keep ordering diagnostics and own pending records across refill |
| [join](../../commands/join/internal/driver/main.mbt) | Group equal keys and batch complete output records | Duplicate groups require their output product; unpaired/header rules remain distinct |
| [jq input](../../commands/jq/internal/driver/cursor.mbt) | Scan each available byte chunk synchronously while framing complete JSON values | Quoting, nesting, concatenated values and late parse errors determine safe emission |
| [jq ordering and grouping](../../commands/jq/internal/ast/evaluator_collections.mbt) | Evaluate each key stream once, retain original values and preserve stable ties | Lexical bindings, empty/multiple keys and object key semantics cannot use debug-string equality |
| [seq](../../commands/seq/internal/driver/integer.mbt) | Checked Int64 admission and synchronous digit/output batches | Overflow, nonintegral values and formatted output use the exact numeric path |
| [cmp](../../commands/cmp/internal/driver/main.mbt) | Quiet byte-span comparison stops at the first mismatch | Reported differences, offsets and input-error ordering use their command-specific paths |

Jq collects the complete key stream for each item in input order, including
any reads requested by the filter. [jq 1.8.2](https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv_aux.c#L702-L727)
breaks ties with the original index. Here a stable sort of indices preserves
that order in O(n log n) comparisons and O(n) extra space plus key storage.
Grouping and deduplication scan consecutive equal keys. Extrema use one
linear scan and retain the first minimum or last maximum.
The [engine corpus](../../commands/jq/engine/adapter_test.mbt) covers stable
ties and composite keys. Only distinct decimal spellings tied in binary64
need decimal parsing. The [comparator](../../commands/jq/internal/ast/interpreter_compare.mbt)
uses this rule for ordinary equality and nested keys as well as grouping.

## Verification routes

Use `sort-spill`, `sort-fractional-fields`, `diff-byte-pipeline`,
`patch-byte-records`, `join-record-output`, `comm-borrowed-merge`,
`jq-frame-chunks`, `seq-integer-batches` and `cmp-quiet-chunks` in
[protection.json](../../tests/benchmark/protection.json). Independent regressions
must cover exact large decimals, tiny spill budgets, duplicate ties, repeated
diff anchors, complete edit reconstruction and later I/O errors.

The real inventory includes genuine release-pair diffs and distinct copies for
equal-file comparisons. A same-path identity fast path cannot establish content
throughput. Report source size, record/key shape and spill mode separately;
startup-heavy small files do not reveal the same costs as large comparisons.
