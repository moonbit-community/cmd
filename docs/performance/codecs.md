# Codecs and Checksums

## Jq stream events

`Evaluation::emit -> InputCursor::request -> StreamInput::next_event` in
[evaluation.mbt](../../commands/jq/internal/driver/evaluation.mbt),
[cursor.mbt](../../commands/jq/internal/driver/cursor.mbt) and
[stream_input.mbt](../../commands/jq/internal/driver/stream_input.mbt) pulls from a
64 KiB input buffer with an explicit container stack and current path. A pending scalar is
committed only when its delimiter admits it; a completed root string has its
own earlier commit point. Empty containers are leaves, while nonempty endings
emit paths. Adjacent input files feed one reader without inserting bytes.
Reader failures preserve completed output; output failure stops evaluation
without replay. `--stream-errors` discards the remaining fixed jq CLI input
buffer after an error, then clears the parse stack and resumes. File EOF ends
that recovery buffer even when a successful token continues into the next file.

Parsing is linear in input plus emitted path bytes. The live parser retains
one chunk, one scalar and nesting/path state; a single huge string or deep path
can grow. Events copy their paths and the evaluator owns each result.
`--slurp` explicitly retains the complete event sequence.
[`parse_number`](../../commands/jq/internal/ast/number.mbt) preserves coefficient
digits and bounded exponents independently of the evaluator's Double value.
Whole-document parsing was rejected for
this mode because it loses early events and read/error ordering. The independent
[jq fixture](../../tests/fixtures/jq/stream.json), fragmented-reader and injected
failure tests govern this path; no timing or RSS acceptance is claimed.

Normal JSON input uses the same parser with a container-opening callback to
replace repeated object keys before collecting their new children. Rebuilding
documents from leaf events alone was rejected: repeated objects would merge,
and repeated shorter arrays would retain old elements. Only normal JSON mode
retains a complete current value. Raw mode concatenates operand bytes before
line splitting; it does not manufacture a newline at file boundaries.
The project's `--logs` mode retains its separate per-file final records and
strict UTF-8 validation. Input line metadata counts newline-containing parser
buffers, so an unterminated final line does not increment that counter.

The [evaluator](../../commands/jq/internal/ast/evaluator.mbt) returns resumable
steps for values, input requests, failures and continuations. The driver writes
one result before advancing its continuation, so output failures and consumers
such as `first`, `limit`, `any` and `all` stop future input requests. Implicit
input and filter-driven `input`/`inputs` share one cursor, including stream and
slurp modes. Named files close on completion, failure and cancellation.

Bindings carry lexical scopes; filter parameters retain caller expressions,
while value parameters evaluate once per argument result. Reduction drains each
update before advancing its source, retaining the last update as the next
accumulator; `foreach` may emit each update through its extractor. A known-empty
tail lets a single-result bind transfer directly to the next computation rather
than accumulate empty continuations. The 10,000-step tail-recursion and generator
tests check that invariant; they do not establish arbitrary recursion bounds.
Arrays, sorting, grouping and slurp still retain their required results.

[Module linking](../../commands/jq/internal/driver/modules.mbt) resolves ordered
search paths, caches resolved files and checks loading cycles. Definitions retain
their module scope; imported dependencies are not implicitly re-exported.
Source positions drive undefined-name validation before input consumption.
Metadata inspection parses dependencies without linking them. Static
metadata admission rejects effects and generators before evaluation;
invalid library syntax is reported and produces null during metadata inspection.
The independent
[runtime](../../tests/fixtures/jq/runtime.json) and
[evaluation](../../tests/fixtures/jq/evaluation.json) corpora govern these rules.
Jqlog calls `engine.compile -> internal/parser + internal/filter`, then
`Filter::apply -> internal/ast.evaluate` for each valid JSON line. The parser,
resumable evaluator and AST adaptations are shared with jq. Compilation checks
lexical references once; each application uses a fresh scope and collects its
results before the driver writes them. This preserves the per-record output
boundary, at a storage cost proportional to that record's generated results.
Jqlog still reads the complete log input; this refactoring makes no new bounded
input or performance claim. The public value interface rejects module imports
and evaluated host requests; jq's CLI supplies those effects separately.

## Base32 and base64 encoding

Base32 follows `main -> convert -> encode_stream -> Base32Encoder::encode/finish`
in [main.mbt](../../commands/base32/internal/driver/main.mbt) and
[encode.mbt](../../commands/base32/internal/driver/encode.mbt). Encoding reads at most 64 KiB,
encodes complete groups with the byte kernel, then applies wrapping while
carrying the current output column. Base64 uses the analogous byte-group loop
in [encode.mbt](../../commands/base64/internal/driver/encode.mbt).

| Encoder | Complete group | State between reads |
| --- | --- | --- |
| Base32 | Five input bytes to eight symbols | At most four unfinished bytes and wrap column |
| Base64 | Three input bytes to four symbols | At most two unfinished bytes and wrap column |

Work is linear in input plus output size; chunk allocations depend on the read
bound and wrap width, not total input. Complete groups can be emitted before
EOF. Only successful EOF adds final padding and the wrapped trailing newline.
Read failure may leave completed output; write failure is not replayed. The
final newline rules for zero wrapping remain command-specific.

Base32 decoding still reads the complete input before decoding. An encoding memory improvement says
nothing about that path. Tests preserve RFC vectors, all byte values, arbitrary
wrap columns, cross-read carry, open input and later read/write failures.

The `c4ea779` local macOS comparison qualifies all five base32 rows. Complete
source encoding takes about 7% less time unwrapped and 10% less time wrapped
against the original audit baseline. Separate 32 MiB resource probes reduce
peak RSS from 219–272 MiB to about 20 MiB. Small inputs and fragmented transports
have separate rows; these numbers are not command-wide guarantees.

## Base32 and base64 decoding

Base32 follows `convert -> read_input -> decode_to_writer -> decode_block`;
Base64 follows `main -> decode_stream -> stream.read_chunk -> decode_quad`.
Both byte decoders commit a byte after validating its contributing symbols,
before examining later symbols or canonical tail bits. Thus an invalid tail can
leave useful earlier bytes; validating an entire quantum before appending any
output would lose required failure prefixes.

At EOF, absent padding is completed only if the remaining quantum contains no
explicit `=`. A complete padded group does not prohibit a following group.
Incomplete explicit Base32 quanta fail before emitting any of their bytes;
Base64 retains determined bytes from that incomplete quantum. Canonical tail
masks and GNU 9.11 source contracts are recorded in
[ADR-0008](../adr/0008-data.md#search-and-codecs).

Base32 retains whole encoded input, then writes each decoded quantum; Base64
retains a quantum across reads and at most one read's decoded output. Decode
errors flush only the determined prefix. Normal writes and error-path writes
are outside any catch that could replay them. The package tests inject partial
writer failure and check its cause and exact write count; Base64 also crosses
the public 65536-byte read limit with a shifted quantum. CLI vectors in
[base32.json](../../tests/cases/base32.json) and
[base64.json](../../tests/cases/base64.json) have independent expected bytes.
These correctness changes make no new timing or memory-acceptance claim.

## Streaming checksums

The [digest reader](../../core/checksum/engine.mbt) counts input bytes once
and supplies the final length to the POSIX CRC. A full-width digest is
returned directly. Only a shortened fixed digest needs a prefix copy.

For each full four-byte group, the [POSIX CRC](../../core/checksum/legacy.mbt)
combines the current value with a big-endian word. Each byte contributes
its table value advanced by zero, one, two or three trailing zero bytes.
XOR combines the four independent contributions. The extra three 256-entry
tables cost 3 KiB and are derived from the single-byte update, which also
handles tails and length bytes. This keeps chunk boundaries independent
of word alignment.

[BLAKE2b](../../core/checksum/blake2b.mbt) keeps one 128-byte block pending.
The next byte proves that a full block can be compressed without the final
flag. At EOF the pending block gets the flag, including for exact multiples
of 128. Bulk copies fill the buffer and sixteen little-endian loads read its
words. This keeps one path for split and whole blocks with linear work and
constant state. The [incremental vectors](../../core/checksum/algorithms_wbtest.mbt)
cover empty input, full blocks and reader boundaries.

## Archive selection and extraction

[ZIP patterns](../../core/zip_glob/patterns.mbt) index exact names and scan
wildcards in operand order up to the first exact hit. An unrestricted final
star compares a literal suffix once. A component star before a separator
scans to the next slash and preserves the earlier recursive match position.
A pattern can retry a suffix at successive input offsets. Matching uses
constant stack space. [Selection tests](../../core/zip_glob/patterns_test.mbt)
cover precedence and component boundaries.

[Extraction](../../core/archivefs/extraction.mbt) checks all selected paths
in a shared directory tree before writing. Comparing an existing file checks
its size and consumes matching slices until EOF. [Backup copies](../../core/archivefs/replacement.mbt)
also stream in bounded chunks, so neither operation needs another buffer
as large as the file. Replacement needs temporary disk space for the new
contents and any requested backup. [Failure tests](../../core/archivefs/members_wbtest.mbt)
cover cancellation and occupied backup names.

## DEFLATE encoding

The [gzip codec](../../core/gzipops/codec.mbt) feeds 64 KiB input slices to
`moonbitlang/core/compress/flate.IncrementalEncoder` and drains each output
slice before reusing its buffer. The encoder owns match history and block
selection. The codec writes the level-dependent RFC 1952 header, feeds each
input slice to `justjavac/crc32.update`, and writes the IEEE CRC-32 and byte
count modulo 2³² in the trailer. The [level tests](../../core/gzipops/deflate_encoder_wbtest.mbt)
check round trips and headers for levels 1 through 9. Named replacement and
metadata restoration follow the [filesystem profile](../adr/0004-filesystem.md).

With `--rsyncable`, the encoder keeps a rolling sum of the preceding 4,096
input bytes. Once the window is full, a sum divisible by 4,096 requests a
byte-aligned flush. A sync flush retains the match dictionary across blocks.
The public encoder accepts flushes at byte positions. Dense hits are spaced
at least 258 bytes apart, the longest DEFLATE match, to bound output growth
on repeated data. GNU finishes its current token before flushing, so the
compressed bytes can differ. Scanning takes linear time and one 4 KiB window
per member. The process test measures the common compressed suffix after an
insertion and decodes each encoder’s output with the other implementation.
[Window selection](../../core/gzipops/rsync.mbt) ·
[Process test](../../tests/scenarios/compression.mbt)

## Buffered DEFLATE decoding

The [member reader](../../core/gzipops/codec.mbt) checks optional header fields
in borrowed input slices and verifies the trailer of each member.
[inflate.mbt](../../core/gzipops/inflate.mbt) owns block state, Huffman trees,
output history and the running member checksum. Its
[ready-span loop](../../core/gzipops/inflate_ready.mbt) decodes synchronously
only while six input bytes are buffered, the upper bound for one complete
length/distance token. It refills the bit cursor two bytes at a time. The
two codes need at most 15 bits each and their extra fields need at most
5 and 13 bits. Three refills therefore cover even the longest token. The
cursor retains unused whole bytes for the next block or member trailer.

`NeedInput`, `NeedOutput`, `MatchTail` and `EndBlock` return control to the I/O
owner. A decoded match crossing the output boundary saves its remaining length
and distance, flushes, then continues through the same overlapping history.
Exactly full output must flush before the next symbol. Short input uses the
same primary and secondary tables. Each short code fills every entry with
that prefix. A lookup can use zero for missing high bits when the selected
code fits the available bits. Otherwise it requests another byte. EOF at
that point means truncation. This avoids building a separate code map.

The decoder allocates one output buffer per stream and builds the fixed
trees on the first fixed block. Dynamic tables are local to their block.
The member's flushed size and pending count bound its history. Before the
first flush only pending bytes are valid. After a full flush the entire
32 KiB window is available. Resetting the member size after the final flush
prevents a match from reaching into the previous member without clearing
the buffer. Decoding takes linear time in input and output bytes with
bounded working memory, including for streams with many short members.

The standard raw decoder returns consumed and produced counts only for successful steps. The command keeps its decoder so a late format error can emit bytes already decoded during that step.

Input and output windows are 64 KiB and history is 32 KiB. Each flush updates
the IEEE CRC-32 and member size over the pending output slice, including the
last partial slice and slices decoded in test-only mode. The writer receives
each slice at most once. CRC, truncation and read errors preserve the decoded
prefix. [Stream tests](../../core/gzipops/stream_wbtest.mbt) cover fragmented
headers, cross-buffer members and failures after output has begun.

## Approaches already tested

| Approach | Why it is not in the current implementation | Condition for another trial |
| --- | --- | --- |
| Packed Huffman entries plus earlier buffered decoder | Incremental gains did not qualify the complete cumulative stored-block controls | Isolate representation from the current loop and qualify all codec artifacts and modes |
| Earlier deferred CRC implementations | Dynamic decoding regressed about 7–14% in those trials | Compare library updates on the same stored, fixed and dynamic workloads |
| Wider CRC16 slicing | Stored decoding regressed over 50% in a stable first window | Identify a different execution/layout mechanism; table width alone is not evidence |
| Flat CRC8 tables / direct DEFLATE symbol maps | Promising individual rows still failed complete stability gates | Preserve all stored/fixed/dynamic/member controls and establish a changed hypothesis |
| Unrolled LZ comparison | Qualified rows still cost about 2–3% with no compensating requirement | Demonstrate a concrete benefit on the same registered encoder workload |
| SHA-1 schedule/block trials | Source-file gains did not qualify every affected checksum artifact | Check all changed artifacts, block boundaries and chunk/padding cases |

The complete [historical trials](https://github.com/moonbit-community/cmd/blob/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/docs/adr/0003-streams.md#byte-ownership-and-crc-follow-up-2026-10-31)
retain failed windows and superseded intermediate acceptances. None of these
rejections means the current ready-span decoder is unadopted.

## International URL-host conversion

Added 2026-11-09; correctness work, without performance qualification.
`transfer -> ParsedUrl::for_transfer -> transfer_host -> idna_host` in
[url_wire.mbt](../../commands/curl/internal/download/url_wire.mbt) and
[idna.mbt](../../core/netops/idna.mbt) decodes host escapes, applies the selected
input profile, and then converts Unicode hosts. ASCII input takes the command's
bypass path. Unicode properties use binary searches over immutable sorted
Unicode 15 ranges, followed by the released NFC and Punycode primitives.

The mapping pass bounds emitted codepoints below 255 before NFC; encoded labels
are at most 63 bytes and the complete name is at most 253 bytes, or 254 with a
trailing root dot. Input scanning remains linear even when ignored characters
produce no mapped output. Intermediate normalized labels and validation arrays
are bounded by the admitted mapped host. The immutable generated tables add
artifact/startup cost; that cost has not been measured or accepted here.

Nontransitional failure retries the entire original host transitionally. It
does not concatenate labels converted under different modes. Fixed-profile
admission retains the pinned category override, ContextJ and bidi behavior and
ACE round-trip checks in [idna_validation.mbt](../../core/netops/idna_validation.mbt).
The canonical host remains a structured field: mapped slash, at-sign, colon
or brackets cannot become new URL syntax, credentials or a loopback exception.

Using the released generic IDNA converter directly was rejected because its
Unicode version and domain-wide bidi/fallback rules differ from the fixed
oracle. Reconsider that choice only when the public converter can select this
profile or an explicit compatibility decision advances the oracle. The full
independent data and regeneration command are in the
[fixture guide](../../tests/fixtures/idna/README.md); NFC corpus tests, private
converter controls and the [raw command scenario](../../tests/scenarios/network/idna.mbt)
establish different layers of correctness. [ADR-0005](../adr/0005-transfer.md#international-url-hosts)
owns input, proxy and cookie boundaries.

## HTTP framing and payloads

The [wire reader](../../core/netops/http_wire.mbt) scans each pending block
for LF and retains the unfinished line across reads. Line work is linear in
the bytes examined. The reader bounds one line at 65,536 bytes before LF
and the cumulative response headers at 1 MiB. Repeated fields keep their
original order and join once per name. Set-Cookie fields stay separate.

A whole payload block can pass directly to the consumer. A slice shares a
block with framing or later data, so the reader copies that slice. The
[exchange tests](../../core/netops/exchange_wbtest.mbt) exercise bounded
reads and termination inside each stage of a chunk. The
[wire tests](../../core/netops/http_wire_wbtest.mbt) check the line limit,
callback failures and the distinction between chunk and payload bytes.

## Wget cookie selection and persistence

Physical response callbacks in `core/netops` carry bytes through the command's
`http_headers.mbt` admission state before `http_wire_cookie` extraction. The
private one-byte projection used for Cookie grammar retains all octets; readable
header strings are never used to reconstruct wire bytes. Curl folds admitted
continuations and observes informational cookies; Wget keeps its distinct
control-byte and final-block rules. Both preserve admitted prefixes at EOF.
Configuration parsing stays at the CLI boundary, including Curl's typed
header-file provenance and Wget's distinct setting normalization.

Wget's domain table reproduces the fixed GNU hash-table slot iteration, growth
and deletion behavior. Jar saving groups records once, then walks domain slots
and each chain, using linear extra storage. Replacement, selected-cookie sorting
and duplicate scans retain their existing costs below. The fresh
[HTTP corpus](../../tests/scenarios/network/http_cookie.mbt) checks exact jar
bytes, second-process reloads, raw request fields and response effects. Neither
the table layout nor byte preservation establishes timing acceptance.

`HttpWire::response -> wget_wire_cookie -> CookieJar::receive` separates
field extraction from domain/path admission. The extractor scans quoted and
unquoted parameters once, preserving Wget's ASCII whitespace, quote and RFC
2231 adjustments. Response parsing retains the existing header limits; trusted
jar input does not gain a new size limit in this repair.

`CookieJar::replace` keeps the first domain-chain spelling and places each new
or replaced Wget cookie at the head. `header_for` selects domain, port, path,
expiry and Secure matches, orders domain chains, retains the last identical
name/value pair, then orders by domain/path quality and name/value. Pair
identity must precede serialization: `a=b` plus `c` differs from `a` plus `b=c`.
Sorting by quality before removing duplicates was rejected because it selects
the wrong path representative. Saving preserves chain order; reloading reverses
that order and can change the representative, which real two-process controls
observe explicitly.

The current array insertion and duplicate scans use quadratic comparisons in
the number of selected records, plus UTF-8 domain/path comparison costs. Extra
selection storage is linear. No timing or resource acceptance is claimed.
Any indexing optimization must retain the chain representative, replacement
order, port identity, jar failures and raw sequence in
[`network-wget-cookies`](../../tests/scenarios/network/wget_cookies.mbt), with
the frozen corpus in [network fixtures](../../tests/fixtures/network/README.md).
Date profiles and Domain-normalization limits remain in ADR-0005.

Domain admission keeps an independent view of the stored key. The private
[`wget_cookie_domain_allows`](../../commands/wget/internal/download/wget_cookie_domain.mbt) uses
ASCII case-folded, leading-dot-stripped PSL lookup for ASCII inputs and the
fixed non-NLS Wget fallback for non-ASCII inputs. The latter counts labels
and UTF-8 bytes without IDNA or Unicode normalization. Actual URL conversion
occurs earlier and can select a different admission path. Both scans are
linear in their input lengths; splitting labels allocates linear storage.

Curl's stored creation order stays in the existing array. Saving selects Curl
entries through a backwards cursor, using linear time and constant extra cursor storage. A private live
marker distinguishes response cookies from file imports; reloading a file
cannot overwrite a response key. Loading before each URL/retry preserves real
file changes and deletion/refill behavior, with file I/O and parsing costs on
each transfer. Caching the first file contents would change observable behavior.
Expired response records retain their live marker until a cleanup boundary.
Saving after every Curl operand, but not between retries, provides one such
boundary; it also makes input/output aliasing and `-c -` observable. Expiry
cleanup scans the existing array linearly. Successful HTTP retry decisions stay
in the command layer after body completion, so no synthetic early HTTP error
can discard body bytes or replace the terminal status of a declined retry.
The [Domain scenario](../../tests/scenarios/network/cookie_domains.mbt) checks
two processes, raw Host/targets, unchanged inputs and original saved row order.

Numeric expiry uses the private [prefix parser](../../commands/wget/internal/download/wget_cookie_number.mbt).
It scans the C-locale prefix, delegates a valid decimal substring to the released
binary64 parser, and converts hexadecimal digits directly. The hexadecimal path
retains at most 53 significant bits plus guard/sticky state, rounds ties to even
once, and handles subnormal exponents before constructing a power of two. Its
digit scans take linear time and constant auxiliary space. Decimal conversion
retains the public parser's storage costs. No new maximum is imposed on imported
numeric fields; response Max-Age retains Wget's existing 31-byte maximum.

Ordered expiry operations preserve the original Double and explicit deletion
state until one jar timestamp is available. Converting immediately to Int64 was
rejected because a nonzero fraction, floating zero, rejected -1 and overflow
produce different mutation and persistence effects. Saving rounds Int64 through
binary64 but formats the integral magnitude directly, avoiding exponent notation
and preserving the oracle's rounded digits near 2^63. Fixed-clock tests own time
boundaries; [frozen CLI inputs](../../tests/fixtures/network/wget-cookie-expiry.json)
own real storage/reload expectations. This adds no performance acceptance claim.

Wget [date parsing](../../commands/wget/internal/download/wget_cookie_date.mbt) keeps four explicit
layouts in upstream order. A shared cursor scans English names, bounded decimal
fields and exact punctuation; format spaces consume zero or more ASCII spaces.
The numeric scanner preserves the range-dependent stopping rule, since adjacent
year/time fields can select an earlier format. Original text remains available
for the case-sensitive trailing GMT check. Starting at the month's first valid
day and adding day/time offsets implements UTC normalization without asking the
public calendar constructor to accept an invalid date. A valid result of -1 is
then rejected explicitly. Reusing Curl's permissive token scan was rejected
because it changes accepted grammar, year mapping and calendar normalization.
The field owner bounds input below 128 UTF-8 bytes; the fixed number of scans
is linear in that bounded input with one lowercase copy. The date corpus and
private regressions preserve these rules without establishing timing acceptance.

## Verification routes

`base32-byte-encoding`, `base64-byte-encoding` and `inflate-ready-spans` in
[protection.json](../../tests/benchmark/protection.json) bind current sources,
private regressions and real rows. Codec controls include stored/fixed/dynamic
blocks, concatenated members, overlapping copies, maximum distance, short input,
exact-full output, trailer ownership and failed writes. Checksum vectors and
incremental chunk tests live in [core/checksum](../../core/checksum/).
Keep codec algorithms separate from their command adapters and digest records.
