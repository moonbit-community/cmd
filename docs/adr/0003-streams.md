# ADR-0003: Streams, Ownership and Bounded Search

Status: Accepted
Date: 2026-09-05
Updated: 2026-11-17

## Decision

Dependencies flow from command adaptation to domain implementation to shared
runtime mechanisms and algorithms. Keep one `cli/core` module. Introduce a
shared mechanism when two actual consumers need the same contract; validation
tools are legitimate consumers of catalog metadata. Keep command dialects,
traversal policy, error ordering and specialized loops with their owners.

Borrow mutable storage only within its valid synchronous scope. Records that
survive refills must own bytes or retain immutable backing storage. Commit each
output event once; a declined buffered admission has no effect, and a failed
write is never replayed during cleanup. Budgeted storage is not a process RSS cap.

Resource cleanup and output flushing have different cancellation contracts.
Directory removal and direct-child completion expose `nocancel` when their
implementations already guarantee it; temporary-file rollback is explicitly
protected. Ln/mv destination rollback remains cancellable: cancellation can
arrive after the link or rename committed, and restoring the old destination
then could discard the new result. Preserve both the moved bytes and backup;
the [mv cancellation regression](../../commands/mv/internal/driver/cancellation_wbtest.mbt)
injects cancellation immediately after rename. Buffered output flushes remain
cancellable under downstream backpressure. The affected rollback and output
functions acknowledge `cancellable_defer` locally;
shielding those writes could make a cancelled command wait indefinitely for a
reader. Keep all other warnings enabled. The blocked-writer test in
[paste](../../commands/paste/internal/driver/output_wbtest.mbt) covers serial and parallel flush
cancellation. Reconsider shielding output only with a bounded completion
contract and equivalent cancellation regressions.

The `tac` command shields its spool cleanup callback through public
`async.protect_from_cancel`. The published core 0.9.0 interface declares directory
close cancellable, unlike the current workspace annotation. Requiring a
`nocancel` callback would therefore compile in the workspace but fail an
isolated packaged check. The command's protection preserves real temporary-file
cleanup after cancellation without forcing a core release; its cancellation
test includes a cancellable suspension before removal. Publication dry runs
must validate the extracted module against its published dependencies.
Sort likewise protects owned spool removal against the published core 0.9.1
interface. Its regression observes real disk runs before cancelling a blocked
writer, then requires owned directories absent and unowned files preserved.
Only cleanup is shielded; output backpressure remains cancellable.

## Package ownership

Command roots contain only the binary entry, configuration, generated
interface and documentation. Each entry delegates to `internal/driver`, which
owns argument adaptation, diagnostics, exit status and I/O ordering. Small
commands retain a single driver. Domain packages exist for an actual boundary:
`sort/internal/order` owns key preparation and comparison and uses
`sort/internal/decimal` for exact decimal keys. `sed/internal/program` owns the
script compiler, pattern spaces and substitution; `find/internal/expression`
owns expression parsing, effect-preserving optimization and timestamp windows.
`make/internal/syntax` owns word, assignment, rule-separator and recipe grammar;
`tr/internal/sets` owns set expressions; `printf/internal/format` owns formatting
and ordered diagnostic data. `diff/internal/compare` owns edit alignment and
patch rendering, `patch/internal/hunks` owns patch parsing and application, and
`fmt/internal/reflow` owns paragraph layout. `expr/internal/expression` owns
precedence and evaluation, and `tree/internal/pattern` owns byte-pattern
compilation and matching. `hexdump/internal/format` owns custom format compilation,
the format program and rendering; `od/internal/format` owns typed binary fields,
endian conversion and row rendering. `xxd/internal/codec` owns dump rows and the
incremental reverse decoder; its driver translates decode failures and retains
seek, flush and output ordering. `column/internal/layout` owns byte fields,
width observation, bounded field plans and resumable row rendering, while the
driver owns disk snapshots, cache admission and page I/O. Their private
tests move with the implementation; path admission and process effects remain
driver tests. Existing jq, rg, curl/wget and typst library boundaries remain
command-owned. A directory move does not justify a shared runtime abstraction
or a package version bump.

Package fixtures are local to their owning module. Jq and jqlog each retain an
attributed copy of the original adapter corpus because they are independently
resolvable modules. Current tests may consume owner fixtures in one direction;
published expectations retain their independent frozen copies. Missing files
fail, and neither root discovery nor another command's internal source tree is
a package-test dependency. Preserve corpus bytes, IDs and independent expected
values when moving tests. Test names describe obligations, not a target coverage
percentage or an implementation phase.

`tools/run.mbtx` is the development entry. General orchestration, generation,
CI helpers and the release executable live under the local `cmd-tools` module;
real-command scenarios, observation facilities, benchmark/resource programs and
frozen acceptance inputs remain under `tests`. There are no forwarding entries
at the retired paths. Tool tests are adjacent to their owning packages.

The parser entry point is `cli/core/args`. It re-exports the original
`cli/core/cli` declarations. Moving the error definitions would change the
identity of errors used in callbacks and break qualified constructor patterns
in existing consumers. Revisit ownership when the compiler can re-export
those patterns unchanged or at a breaking API release.

Each command's `options.json` owns option spellings, value forms, descriptions,
mechanically stated defaults and parser bindings. The pure MoonBit metadata
tool chooses the package from each table kind and emits args and argparse
tables, rg flag definitions, typst argument
definitions, structured help, README tables and catalog option IDs. Semantic
catalog IDs remain coverage bindings, not additional CLI spellings. Custom
normalization, validation callbacks, priority and error ordering stay in the
driver. Help layout and historical wording are explicit metadata; generation
must preserve observable bytes. Negative aliases and fixed defaults are generated
alongside their positive options; contextual precedence remains command policy.
Typst's pinned short and long subcommand help uses declared structured variants.
Jq's renamed token variants retain explicit legacy diagnostic labels so that
parser errors and independent lexer records keep their existing text. Runtime
binaries never read these declarations.
`moon.mod` alone declares module identity and version, and each driver's build
rule ships the generated constant. Generation checks fail on drift.

Published acceptance resolves exact coordinates from the selected commands'
`moon.mod` declarations once, records them in the report and refuses missing or
incorrect coordinates without fallback. Release eligibility and case selection
remain versionless policy. `latest.json` and `latest-cases.json` retain historical
publication records and independent expectations; acceptance does not rewrite
them or use their old version table as a launch target. An unpublished candidate
dependency remains an explicit standalone-resolution limitation until a
separately authorized publication or isolated candidate-workspace check.

The restructuring is local development work. Preserved optimized sources,
artifacts and workload registrations are evidence inputs, not renewed timing
acceptance. Required three-platform development CI, Linux differential and
exact-coordinate publication acceptance remain separate gates. Reopen these
boundaries only for a demonstrated ownership, independent-build or observable
behavior defect, with the affected scenarios and cleanup obligations retained.

The 2026-11-15 macOS restructuring check reproduced an intermittent
`touch-existing-boundary` snapshot failure with both the saved original Wasm
and the candidate (one failure in 30 fresh-directory runs for each). The
existing-file rejection path and snapshot observer are unchanged. This is a
pre-existing observation failure, not a relaxed command contract; the differing
metadata field and root cause still need investigation. Preserve failed reports,
all timestamp/identity assertions and the exact rejection expectation. Reopen
the observer separately with before/after metadata evidence; a later successful
run does not resolve this intermittent defect.

The strict Linux reference requires an x86_64 Linux kernel, shared fixture paths
and loopback networking between the test driver and Docker daemon, and the
registered observation tools and fixture permissions. The ordinary driver and
oracle invocations share CI's `0022` umask; explicit umask scenarios retain their
selected masks. Rosetta binfmt execution
and an outer container with isolated paths or networking are not equivalent:
they can alter command names in diagnostics, suppress subprocess observations,
prevent tracing and make fixtures unreachable. Coreutils must also pass the
reviewed glibc long-double formatting probe at image build time; Rosetta can
change a configure result and select a different formatter from the same source.

Oracle verification checks the Dockerfile, inventory script and entrypoint
inside the immutable image, the complete executable inventory with empty stderr
and the source/distribution checksums. An older image can lack executables
even when the local recipe is current. Its entrypoint also controls the
creation mask used for file comparisons. Reopen product defects only with independent original
expectations and a fresh complete run in the required reference environment;
never normalize these diagnostics, replace expectations or count unavailable
observations as parity. Local differential acceptance still does not replace
required three-platform CI or performance qualification.

The [native Linux rerun at `7f69162a`](https://github.com/moonbit-community/cmd/actions/runs/43682839998)
passes all 2,894 selected comparisons, including the original 97 failed and 41
unavailable records, with the original network deadlines. This establishes the
registered reference-environment observations; it does not broaden the supported
command dialects or resolve the separate intermittent macOS touch observer.

The issue #34 release assigns byte-preserving HTTP headers,
physical response-line callbacks and explicit payload chunking to core 0.11.0.
Curl and Wget are its two real consumers. Header admission, Cookie storage,
configuration and generated request-field defaults stay with each command;
core owns transport and framing. Jq's incremental event parser and decimal
literal spelling stay in jq and use its existing core dependency. Unchanged
commands keep their published coordinates. These correctness changes have no
formal timing acceptance; the existing protection registry remains authoritative.

Jq owns one parser, AST and resumable evaluator under `internal`, together with
the original MoonJQ 0.2.0 attribution and retained regression coverage. The
evaluator handles slicing and ordering directly. The private jq driver owns
argument mapping, module loading, shared-input continuation and rendering;
language packages never depend on that driver.

The public `cli/jq/engine` package exposes an opaque compiled value filter,
compilation and per-value application. Jqlog depends on this interface instead
of copying the language implementation or importing jq internals. Its private
driver retains JSONL admission, options and per-line output. Both consumers
use the same corrected value semantics; old jqlog language defects are not a
second evaluator profile. The engine collects a record's results before return,
rejects module imports and fails evaluated host requests explicitly.

This intentionally couples jqlog's selected engine dependency to jq's module
version, with jq published first when both change. Jq-only CLI changes do not
require a jqlog release. Keep the two MoonX command coordinates; reconsider a
separate engine module only when independent consumers need a separate release
lifecycle. See ADR-0008 for language and effect boundaries.

The 2026-11-10 release assigned the incompatible internal source API
changes to core 0.10.0. Its 74 published command consumers selected that coordinate;
the issue #34 release moves Curl/Wget to 0.11.0 and retains the other 72 bindings.
The independently accepted older coordinates remain immutable. Command version
output and dependency declarations advance together. Development CI, registry
builds and exact-version MoonX acceptance remain separate release gates; this
release does not add formal performance qualification.

Find's expression optimizer, action evaluator, stat cache and time windows stay
private to `commands/find`; standalone test's argc and file-predicate rules stay
private to `commands/test`. Their dialects and missing-file time relations are
not interchangeable with the shared shell. The issue #29 repair uses existing
published core interfaces and adds no shared runtime mechanism or core API.
Keep the original postorder stat snapshot while refreshing directory listings;
do not trade observable error/action ordering for generic traversal reuse.
Reconsider sharing only with two real consumers of the same contract. The
[execution guide](../performance/execution.md) owns call paths and costs;
[ADR-0004](0004-filesystem.md) owns public-API boundaries. No new performance
acceptance is inferred from the correctness repair.

The shared shell owns interpretation for sh, make recipes and split filters.
Keep printf parsing, test expressions, here-document scanning and stream aliases
private to that package. Make-specific expansion, prerequisite planning and
jobserver token ownership remain in the make command. These are actual consumers
and existing domain boundaries, not a new generic command framework. Shell
captures retain raw bytes; merged child stdout/stderr use a single pipe, and
printf clears submitted output before awaiting the writer so cleanup cannot
replay a failed write. See [ADR-0007](0007-language.md) for finite language scope.
The target-size repair introduced shared behavior in core 0.9.3. The subsequent
all-predicate raw-path repair requires core 0.9.5 and updated sh/make/split
dependencies. Other command coordinates stay unchanged.
No timing cost or performance acceptance is established by source changes or
correctness receipts; changed artifacts remain subject to the protection registry.

Argument normalization belongs to each command. Consume option values and
respect `--` before expanding aliases; values and filenames that resemble an
implementation key must remain data. Reject private keys as raw options rather
than accidentally exposing adapter internals. The shared catalog's option
strings are semantic coverage identifiers, not a complete accepted-argv grammar.
The existing identifiers remain stable; exact public spellings, project aliases
and diagnostic limits are recorded in the
[support profile](../compatibility.md#extensions-and-diagnostics), command help
and READMEs. This clarification changes no core runtime/API and does not require
a core release. Reconsider the metadata representation only if a real consumer
needs a separately validated spelling grammar; do not derive acceptance from
catalog membership.

Ordinary usage errors retain command-specific upstream status contracts.
Capability refusals are distinct, as are committed bytes/effects before an
error. Local exact diagnostic assertions may use a documented narrower
upstream category comparison for host messages or help trailers; neither
generic text nor a nonzero status alone establishes correctness. The f17 cases
exercise the actual aliases, empty/invalid input, literal operands and option
values. Registry entries are definitions, not execution evidence.

The 2026-11-09 validation simplification retires per-assertion review files,
proof receipts and assertion-source sealing. Direct assertions and original
corpora retain their expectations. The runner requires exactly one terminal
result per selected case and rejects missing results, undeclared skips,
deadlines, cleanup failures and report failures. Build products and execution
tools once per target/profile in CI; standalone entry commands prepare their
own required artifacts. Keep immutable oracle identity and performance
baselines independent from this retired correctness proof chain. Historical
reviews remain in Git. Reconsider additional metadata only for a concrete
execution or selection defect, not to reproduce assertions in another format.

| Package | Responsibility |
| --- | --- |
| core/args / tests/harness/catalog | Runtime argument parsing and diagnostics / validation-only command records, case index and release policy |
| platform / process | Honest capability queries / execution context and direct-child lifetime |
| fsops | Shared path relationships, output handles, timestamps and backup mechanisms; command-local copy, removal and mode policies |
| fswalk | Directory handles and requested observations; callers own sorting, pruning and links |
| stream / tempio | Record and output ownership / exclusive temporary storage; tac owns positional range copying |
| bytesearch / bytere | Reusable byte kernels / C-byte regex semantics and bounded accelerators |
| checksum / checksum/cli | Incremental algorithms / command records, files and diagnostics |
| gzipops / gzipops/cli | Codec state and history / command options and execution |
| shell | Session and control-flow state; sh, make and split own orchestration |
| netops / curl and wget internals | Scoped single-request transport, URL/IDNA/PSL mechanisms / command-owned Cookie, authentication, redirect, retry, resume and output policies |
| numfmt / time_zone | Exact fixed-profile numeric formatting / checked timezone conversion |
| jq engine and internals | One parser and resumable evaluator, an opaque public value-filter API and private CLI effects; preserve lexical bindings, assignment paths and original shared expectations |
| jqlog command internals | Private JSONL driver consuming cli/jq/engine; retain line admission, option meanings and per-record output |
| textwidth / quoting | Shared scalar decoding, display widths and tab stops / byte-preserving file name quoting. Commands own column movement and diagnostics. |

The network boundary is command adaptation, private download policy and one
shared transport exchange. `with_response` closes its streaming response on
return, error and cancellation. Raw incomplete headers/body boundaries remain
observations for each command to interpret. Upload/read counts survive transport
errors; output owners retain commit counts and uncertain write effects. There
is no shared command profile or aggregate policy-options switch. Keep Curl's
4096-byte file commit path and Wget's immediate output/resume path explicit.
The original 594 Cookie and 73 authentication records run beside their owning
implementations; complete CLI differential and published routes remain intact.
Reconsider shared policy only when real consumers require the same stable
contract, without command-identity branching.

Timezone conversion uses the declared released `x/time` public TZif loader and
`ZonedDateTime::from_plain(..., disambiguation=Reject)` for validated equivalent
inputs. The adapter owns TZ/TZDIR/path I/O, bounds both TZif blocks and rejects
leap records. It decodes a local history only for literal nonstandard names or
when the public loader rejects the file. This preserves footer disagreement,
deferred out-of-range offsets and older versions with extended rule clocks.
Inline POSIX strings use the same [recurring rules](../performance/ordering.md#time-zone-conversion).
Both paths retain gap/fold diagnostics and nanoseconds.
Reopen the retained paths when released public APIs preserve those contracts;
do not import x/internal, add FFI or use host local_zone on Wasm to force
replacement. Core declares its own x dependency so standalone builds use the
same public loader.

The compatibility boundary for internal restructuring is `moonx cli/<command>`:
accepted arguments, output/status, error ordering, filesystem effects and
performance. Internal packages, public source declarations and test helpers may
change without forwarding shims. Published coordinates and their frozen
expectations remain independent; the [core migration table](../../core/README.md#090-api-changes)
still records the historical 0.9.0 contract. A later core release must declare
its intentional source API breaks.

Check both product and test-tool consumers before reducing visibility. Keep
private-state tests with their implementation, and keep generated tables and
imported corpus records even when they have no runtime consumer. The catalog
now belongs to `tests/harness/catalog`: its consumers are Native validation
tools, so it no longer expands the published runtime module.

The 2026-11-09 ownership migration moves recursive-copy traversal/preflight to
cp, octal mode parsing to chmod, removal operand protection to rm, ancestor
protection to rmdir, positional extent copying to tac, and binary sequence
evaluation/comparison to seq. Core retains the cp/mv path relationship mechanism
and private numeric rounding/comparison needed by its formatter. Seq keeps its
own bounded arithmetic helpers rather than publishing an arithmetic API just to
avoid duplication. The test-only backup-name wrapper is removed; its tests call
the private selection directly. The jq driver and the public engine share
one evaluator. The engine runs the original 28-record fixture, with error
tests beside their boundaries.
Expand and unexpand own their grids independently. Reconsider sharing
only for an actual common mechanism and identical consumer contracts; consumer
count alone does not establish that boundary.

Validate stable arguments at their owning entry boundary. Inner loops use those
established invariants; filesystem races, short reads, failed writes and
cancellation remain runtime observations and still need checks. Name a constant
for the policy it owns, or derive a read bound from the actual buffer. Equal
numeric values do not justify coupling unrelated policies. Keep one-use logic
inline unless the helper expresses a meaningful boundary or isolates a complex
operation.

## Typst command adaptation

`commands/typst` owns the migrated CLI driver, document environment, font and
local-package discovery, and watcher. The engine remains the released external
`moonbitlang/typst@0.1.18` dependency. Its dispatcher is internal and its kit
binds directly to a platform implementation with unstable Wasm host calls. Keep the necessary kit
packages private here, with a local pure MoonBit platform adapter. Do not copy
the evaluator, layout engine, exporters or embedded font assets into cmd, and
do not introduce a shared core API without a second actual consumer.

The synchronous engine's filesystem callbacks use released `moonbitlang/x/fs`
APIs. File and font reads can retain complete files. Explicit stdin is read once
through `moonbitlang/core/async/stdio` after argument validation and retained by the
document environment. The same public async API writes binary output and
propagates write failures to a nonzero exit. Metadata commands do not read stdin.
No command-owned FFI, native stub or unstable host declaration is used. External
dependencies may contain code for other targets; only their Wasm implementations
belong to this product's build.

Lexical canonicalization, path-based identity, unavailable terminal detection
and UTC local-time fallback remain explicit limitations. Symlink-aware root
containment is not established. Improve these only with a released synchronous
public API or a reviewed engine integration that supplies async observations
without breaking synchronous callbacks. Full recompilation preserves the
upstream watch model; no performance acceptance is claimed. Network package
downloads, viewer launching, self-update, completion generation, traces and
the HTML HTTP server remain rejected. Each capability needs an implementation
through public MoonBit APIs and registered regression evidence before enabling.

Preserve the migrated upstream tests and keep command-specific integration tests
private. Registered CLI evidence covers metadata, evaluation, imports, embedded
fonts, exact SVG, PDF file/stdout identity, PNG dimensions, page selection,
dependency output, broken output and watch recompilation. A separate PDF reader
checks exported page structure. Export and watch checks are independent
assertions; seven evaluation cases also pass pinned Typst 0.15.1 comparisons on
Linux. This does not establish full Rust Typst parity. The first release,
`cli/typst@0.1.0`, passed three-platform development checks and
[exact-coordinate MoonX acceptance](https://github.com/moonbit-community/cmd/actions/runs/41957907959).
Published watch tests stop the console group, wait for output-stream EOF and
require Windows working-directory release before reporting child cleanup.
Typst has an explicit untimed disposition;
future performance work requires genuine document/font workloads and a fresh
baseline containing all current command artifacts.

## Static HTTP serving

Assign the connection-reuse implementation to serve 0.1.3. The immutable
0.1.2 coordinate retains its close-after-file-response behavior; never replace
that package or treat current-workspace connection assertions as its contract.
The new coordinate must pass the existing static-file and policy scenarios
through exact-version MoonX before its release is accepted.

`commands/serve` declares its CLI with `moonbitlang/core/argparse`, which owns
option syntax, help and syntax diagnostics. The command validates the listen
address and owns listener orchestration. The public `cli/serve/static_files`
package owns URL-to-file mapping, MIME types and the bounded file-copy loop.
Each `Directory::Directory(path)` validates and stores a private canonical root;
`Directory::serve` handles one request. Caller-owned listeners and routing can
select any number of instances without changing the CLI or sharing request
buffers. An optional still-encoded route-relative URL path supports mounted
directories while redirects retain the original public prefix and query.
Serve uses `moonbitlang/core/async/http` and `moonbitlang/core/async/fs` for GET, HEAD, directory indexes and error responses. File responses set `Content-Length` and stream up to 64 KiB per read through the connection. Redirects and completed responses support keep-alive.
The module is independent of cli/core and has an untimed disposition in the
[real workload registry](../../tests/benchmark/real-coverage.json); registered
request/policy scenarios establish correctness only. Add a genuine HTTP workload
and fresh 82-artifact baseline before making performance claims. Path confinement
and its missing race-resistant API are owned by ADR-0004.

## Search ownership and execution

For a regular standard input, `grep -m` stops consuming the inherited descriptor at the last match. A positioned file view reads any trailing context. Linux obtains the initial position from `/proc/self/fdinfo/0`. Darwin duplicates the descriptor through `/dev/fd/0` but the public Wasm APIs expose no current position. Start at zero there, track repeated operands and reject a detected mismatch with the selected record. Identical records at different offsets cannot establish the initial position. Windows lacks an equivalent descriptor path. Revisit when the host exposes the inherited file position and positioned reads directly.

Rg's private driver owns search policy and the concrete matcher adapter.
Regex syntax and automata stay in `internal/regex`; reusable byte mechanisms
stay in `core/bytesearch`. Matcher and searcher cannot import driver, including
through tests. Adapter integration tests belong to driver; private buffer tests
use a searcher-local matcher.

Keep immutable plans separate from mutable buffers, caches and statistics.
Construction budgets, fast-path eligibility and profitability are distinct
decisions. Declined plans replay the original input through the ordinary engine
without duplicating sink begin or events. Short reads are not EOF. Counter
admission cannot depend on an early match or the record being first in a file.

## Input and output mechanisms

Use standard binary readers and writers throughout the pipeline. Convert to
text at UTF-8 boundaries only. `stream.ChunkReader` owns a reusable buffer
and bounds each read without waiting for a full block. Use a positioned
`File::at` view for independent ranges. Match the underlying transport error
when command status depends on the operating system error.

The [test launcher](../../tests/harness/launch_counts.mbt) takes ownership of
the child ends of shared pipes and closes them when spawning returns, including
on failure. Holding another copy delays EOF. Use `Collect` or `FeedFromParent`
directly when the test can acquire the parent endpoint after spawning.

For positive `head` counts, bounded reads preserve the inherited regular-file position. The regular-file record path caps each read at the number of remaining records. This costs more reads for a long final record. POSIX pipes reuse the standard reader's buffered suffix across operands.

Use synchronous loops over already available records and bytes; suspend at
actual I/O boundaries. Coalesce output where it preserves visibility and error
order. Keep early-exit, context, line-buffered and partial-error behavior explicit.
Shared buffering does not require a universal command execution framework.

Base32/base64 encoding retains only unfinished quanta and wrap state between
bounded reads. Base32 decoding retains its whole-input read-error contract.
Rg releases exceptional reader buffers after success or error; active fallback
records and multiline inputs can still grow. See the current mechanisms in
[streams](../performance/streams.md), [search](../performance/search.md) and
[codecs](../performance/codecs.md).

## Streaming and temporary storage

Spool only when semantics require future input, reverse access or bounded
in-memory sorting. Own temporary names exclusively; close handles before removal,
preserve the primary error and report cleanup-only failure. Observable
cancellation requires cleanup, but SIGKILL and machine failure cannot guarantee it.

Sort budgets exclude oversized active records and runtime overhead. Tail retains
the requested suffix plus backing-chunk slack; a selected long record remains
unbounded. Tac regex retains contiguous input; split filter/path state grows
with visited pieces. Csplit and column use indexed disk snapshots with bounded
caches. Details and unlock conditions are in [streams](../performance/streams.md)
and [ordering](../performance/ordering.md).

## Known limits and tradeoffs

GNU diff also consults stdout for a bare `--color` or explicit `--color=auto`. MoonX uses the shared terminal policy for this decision. Explicit `--color=always` enables the palette for redirected output and interactive output.

Vim xxd chooses automatic byte coloring from stdout, including when a named file receives the dump. MoonX exposes the descriptor kind but cannot tell whether a character device is a terminal. Redirected and unverified descriptors use plain output. Explicit `-R always` enables ANSI coloring independently of the destination and `NO_COLOR`. GNU strings `-U highlight` uses the same stdout policy. It emits plain Unicode escapes for redirected or unverified streams. GNU grep’s optional `--color` argument also defaults to this automatic policy. Explicit `--color=always` styles redirected output. Revisit automatic mode when a public stdout terminal query becomes available.

Current support boundaries remain in [compatibility.md](../compatibility.md).
Windows regular-stdin padding in wc needs descriptor metadata. Tac retains
its overlapping-separator discrepancy; rg has no effective DFA byte-budget,
parallel search or mmap implementation. Accounted buffers do not bound all
record, matcher, child, path or output storage.

Accepted timing costs below are dated local decisions, not current universal
slowdowns or permission to waive a failed gate. Full measurements remain in the
[pre-consolidation record](https://github.com/moonbit-community/cmd/blob/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/docs/adr/0003-streams.md).

| Decision | Recorded cost and condition for reconsideration |
| --- | --- |
| File-only removal | On 2026-12-21 the macOS `real-rm-tree` windows against `1583b3f7` took 5.03% and 3.40% longer after the async migration. The first window failed. With file-only removal both windows passed at +3.04% and +2.82%, and the 105-pair median increased 2.72%. Keep the directory protection and remeasure when the host exposes typed file-only deletion in core. |
| Path API migration | On 2026-12-20 local curl downloads took 0.03% and 3.34% longer. The second wget download window exceeded 5%. In a focused repeat curl took 1.4% longer and 1.0% less, and wget took 2.1% and 0.5% less. These stdout workloads do not convert file links. Keep the supported path API and remeasure when changing startup or transfer I/O. |
| Linux mount snapshots | On 2026-12-19 the two focused small-file cp windows took 3.07% and 0.80% longer. This regular copy runs without `--one-file-system` and skips mount lookup. Keep the consistent snapshot and remeasure when changing cp startup or regular-file copying. |
| Filesystem backup recovery | On 2026-12-19 local curl downloads took 0.12% less and 3.08% longer in the two windows. The download path uses output creation and bypasses backup selection. Keep non-replacing recovery and remeasure when changing curl startup or output handling. |
| Byte regex plans | On 2026-12-18 local nl numbering took 3.08% and 0.53% longer. In a focused repeat, tac RFC reversal took 3.74% longer and 0.57% less, and 257-byte pipe writes took 3.52% longer and 0.05% less. These default workloads skip regex matching. Retain the bounded candidate log and remeasure when changing startup or record handling. The 65,537-byte pipe measurements were unstable even with identical binaries. |
| Literal and stream ownership | On 2026-12-18 the local uniq RFC adjacent-record windows took 3.14% and 1.55% longer. The rg regex-count windows took 0.20% and 3.89% longer. Keep stable literal priority and single-consumption output. Remeasure when changing record iteration, literal filtering or buffering. |
| Terminal palette decoding | On 2026-12-18 the two local recursive ls windows measured 0.65% and 3.16% longer than the previous build. Keep the direct literal path and remeasure both tree workloads when changing ls startup or color handling. |
| Tail retained views; xargs streaming lifecycle | 2026-11-01: tail regular stdin 2.52–4.18%; final xargs UnicodeData 3.79–4.54%. Preserve lifetime/error assertions and remeasure all affected modes before changing ownership. Later xargs stability failure remains failed. |
| Sort batch/comparator phase | 2026-11-01: decimal-key 3.30–3.71% against its preceding phase. Later exact-decimal repairs supersede its implementation scope; retain integer, fractional and spill controls. |
| Earlier base32 byte-kernel phase | 2026-11-01: small binary input 1.36–1.57% in one phase and 2.80% in one cumulative window. Superseded by streaming encoding; these are historical costs, not present acceptance. |

Allocation tradeoffs and rejected experiments are explained alongside their
algorithms in [performance](../performance/README.md). Experimental packed-Huffman
and CRC costs are not adopted costs. Noise, RSS observations and throughput
measurements remain separate evidence categories.

## Repository simplification dispositions

The 2026-11-08 source/API survey covered all 82 command modules, shared core and
test infrastructure (992 source files at the baseline). Cross-package usage on
both Wasm and Native, exact duplicate-test bodies and package dependencies guide
manual review; a zero usage count alone is not proof that an API or corpus is
unnecessary. Commands without a justified change retain their specialized code.

| Proposal | Current disposition and next condition |
| --- | --- |
| Share dump-reader loops (C01) | Keep owner-local loops: opening, zero limits, over-skip, rendering and finalization differ. Od/hexdump synchronously consume borrowed input spans; xxd avoids an intermediate array copy. No generic reader framework. |
| Reduce visibility (C02) | Make unused cross-package declarations private, including `teddy_max_literals`, `Algorithm::hex_length`, gzip help and rg implementation constants. `OptionSpec` construction goes through its existing constructors. |
| Remove obsolete APIs (C02) | Under the CLI compatibility boundary, remove unused platform aliases, fsops metadata/atomic-commit/age-bucket wrappers, shell `run` and Typst capability probes. Gzip's bytes-only adapter becomes a private codec-test helper; tools use the real reader entrypoint. |
| Reduce rg traversal | Remove minimum-depth, arbitrary callback-filter and full-path-sort configuration with no CLI consumer. Retain maximum depth, name ordering, ignore rules, link behavior and the original imported corpus records. |
| Reduce Typst watch adaptation | Represent only creation, modification, removal and the two rename directions emitted by the filesystem adapter. Each event owns one watched path. Remove unreachable notify categories and constructor failure handling; retain actual watch acquisition errors, batching, output suppression and rewatching after removal. |
| Consolidate tests | Merge four byte-identical rg test bodies, retaining their names in the surviving titles. Retire tests solely for removed APIs or events the adapter cannot produce; keep failure injection, lifetime, cleanup and independent CLI assertions. |
| Output and transfer ownership | BlockWriter checks span/state at synchronous admission once; slow paths run directly from that result. Keep active/failed state around actual I/O. Transfer output keeps its 4096-byte commit boundary and consumes queued data before awaiting writes. |
| Make `Session::finish` synchronous (C02) | Retain async: EOF now reparses pending source and may execute async `run_jobs`. The earlier synchronous trial predates this behavior and is no longer applicable. Reconsider only if command execution is deliberately moved to another async API while preserving EOF and adapter contracts. |
| Consolidate small packages | Fold octal mode parsing into fsops and combine command contracts with the existing test catalog. Keep catalog declarations separate from runtime parsing; no compatibility forwarding packages. |
| Name owners directly | Remove redundant command prefixes from curl, wget, ls, join and xargs internals. Use `exit_code` for numeric mappings, `input.mbt` for join's reader, and `main.mbt` for the Wasm-capable jq entries. Group Typst argument tests in one file and replace historical audit-number filenames with subjects. |
| Own tests at their behavior boundary | Byte-count algorithm tests move to bytesearch with the implementation. Test the HTTP method table once in netops; command tests retain explicit-method precedence, repeated input mapping and error conversion. Remove a field-by-field constructor test. Keep separate scanner EOF cases for terminated empty and unterminated final records. Imported corpora and frozen published expectations remain unchanged. |
| Simplify errors and checks | Use one diagnostic branch for child-launch failures while retaining env's directory observation and command-specific 126/127 mapping. Remove rg's duplicate error-conversion alias, unused CLI error variants and the unreachable positive-timeout postcondition. Keep I/O races, short writes, cancellation, primary-error precedence and protocol-layer validation. |

Package and file size alone is not a reason to split or merge. Keep specialized
loops and direct command adapters. Curl and Wget error/retry policies, synchronous
Typst host errors and async rg errors retain distinct owners; a generic error or
command framework would conceal their different contracts. Wget's multi-URL
exit-priority correction is recorded in [ADR-0005](0005-transfer.md).

These are development changes, not publication or performance acceptance. On
2026-11-08 the maintainer explicitly deferred performance qualification and
optimization to a separate stage. This simplification stage is accepted through
CLI correctness, architecture review and required three-platform development CI;
incomplete timing coverage does not block its integration. No benchmark threshold
or historical result changes with this scoped decision.

The baseline source at `34bd03be871dbfcd5d3b1b17352fce59296b2d5a` and all 82
optimized Wasm artifacts were frozen before edits. The initial protection run
found 38 changed artifacts, including nine without real timing coverage: sh,
make, mkdir, rmdir, serve, typst, which, mktemp and realpath. Preserve that failed
coverage result and the local subset measurements as scoped observations.
Resume performance work by registering genuine workloads and qualifying complete
old/new windows before claiming performance acceptance. Existing wc/fmt
calibration limitations retain their recorded scope in the benchmark guide.

## Verification and reconsideration

Development correctness and fixed upstream comparison are distinct required
checks. Existing case registrations own external fixture paths; command-local
functional changes select consumers and shared/unknown execution changes select
the full differential. Plain prose, license notices and document assets are
outside these rules. Executable MoonBit documentation remains source; do not
introduce a separate text-review or ownership system.
Git rename/deletion inputs retain both sides, and missing baselines fail closed
to full scope. The Linux required status also checks the comparison's execution
outcome. Same-run artifacts bind source and toolchain without restoring the
retired assertion-proof chain. See the [test guide](../../tests/README.md).

The [dated CI measurements](../../tests/README.md#ci-timing-observations-2026-11-09)
record three warm runs and one explicit cold run with identical execution code,
full upstream scope, stage costs, launch counts and report sizes. The correctness
critical path approaches ten minutes; full mandatory gates and cold image
construction retain their separate costs. Revisit measured package, command-event
and oracle execution costs when reducing latency further, while preserving full
corpora and lifecycle observations. This is CI evidence, not product performance
qualification.

The oracle policy explicitly records unavailable profiles: serve has no matching
upstream executable, jqlog's recorded source label has no runnable image binary,
which has no checksum-qualified image executable, and the local Wasm timeout
command has no published coordinate or registered upstream comparison. Reopen those omissions when a runnable,
immutable applicable oracle profile exists. They are not parity claims.

Reusable oracle workers preserve case directories, environment and temporary
state, and verify process completion before reuse. Incompatible specialized
mount layouts keep invocation-owned containers and are counted separately.
Actual container/launch counts and complete-gate timings determine subsequent
optimization, not the size of a split fast job.

Review dependency direction and ownership with the implementation, using private
ownership tests and independent CLI contracts. On 2026-11-15 the maintainer
removed architecture/naming scanners, fixed command/help counts, generated-version
source checks and the separate candidate-consistency gate. Versions remain
generated from `moon.mod`; registry validation remains in actual execution.
These removals reduce parallel policy machinery without changing CLI assertions
or measurement requirements. Add a dedicated check only if a concrete recurring
defect is not covered at its owning boundary.
Strategy/source/test/workload bindings live
in [protection.json](../../tests/benchmark/protection.json); measurement gates
live in [PROTECTION.md](../../tests/benchmark/PROTECTION.md). New sharing must
preserve bytes, error order and real consumer contracts before timing.
Delivery and publication follow [ADR-0001](0001-evidence.md).
