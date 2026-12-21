# Direct-Wasm resource observations

The manual resource workflow observes selected Linux RSS, temporary disk and
large-input behavior. Ordinary development and release checks do not start it.
The Native package separates process observation (`observer.mbt`), generated
stress input (`inputs.mbt`), exact effect relations (`relations.mbt`), command
arguments (`workloads.mbt`) and execution/reporting (`main.mbt`).

Build the release Wasm artifacts first. The public entry builds the observer:

```sh
MOON_HOME="$HOME/.moon-accounts/cli" moon build --target wasm --release --deny-warn
MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- resources \
  --wasm-root /absolute/current-artifacts \
  --moonrun /absolute/moonrun \
  --oracle-bin /absolute/pinned-oracle/bin \
  --report-dir /absolute/fresh-report
```

Artifacts use `ARTIFACT_ROOT/cli/COMMAND/COMMAND.wasm`. Select a subset with
`--commands`, `--sizes` or `--timeout-ms`. Each command and size must be unique.
See `main.mbt` for defaults. A report directory must be fresh.

## Inputs and effect assertions

Ordinary records are 80 bytes with varying decimal keys. Diff compares distinct
equal files, sparse interior insertion/deletion and distributed interior edits.
Csplit uses repeated interior `SECTION` boundaries and six-digit fragment
suffixes. Every fragment must match its complete declared source interval,
including the final tail; output equality alone is insufficient.

`--long-record true` uses an unbroken ASCII payload with a final LF. Diff and
csplit additionally retain their many-record recipes, with the separate
`single-record-control` regime for the long input. That control changes byte
zero for diff and checks csplit's empty first fragment and complete second
fragment. It does not claim ordinary edit/split coverage.

`--distribution mixed-synthetic` selects deterministic mixed-width records.
When combined with `--long-record true`, only the many-record recipes for
diff and csplit use mixed widths. Single records stay ASCII. The result
records the actual distribution and marks `single_record_control` separately.
Byte profiles include NUL and invalid UTF-8; text profiles keep their explicit
input constraints. Input generation is outside candidate observation. These
public generated stress inputs have `blind_holdout: false` and are excluded
from the genuine-source timing inventory.

All comparisons include actual status, stdout bytes and filesystem effects.
Gzip is decoded by the fixed native observer after execution. Inputs and diff
edit recipes retain their identities. Successful large captures are removed;
failed captures, stderr and report diagnostics remain.

## Observation boundaries

Sampled mode observes direct-child RSS and invocation-owned temporary logical
and allocated disk use, with a 100 ms pause between samples. Observer execution
adds to that interval. Sampled maxima are lower bounds; short allocations can
be missed. First output is the first pipe read or named-file polling result,
including process startup. Sampling stops when the direct child exits and
stdout has drained. A timeout cancels and reaps the direct child. The report
sets `timed_out` and leaves its exit status unavailable. This guarantee
does not extend to arbitrary grandchildren.

`--kernel-rss linux` uses GNU `/usr/bin/time -f %M`, retaining raw KiB data and
converted bytes. It redirects output to files and has no per-row deadline or
first-output observation. The manual CI step's overall deadline can leave
partial evidence. The observer does not provide a Windows RSS adapter.

Children inherit the account environment and use owned `TMPDIR`/`TMP`/`TEMP`.
Residual files are checked after exit. Abrupt process or machine termination
does not establish product cleanup guarantees; those require focused
package/contract assertions.

## Manual profiles and timing

`tools/run.mbtx -- resource-profiles --image sha256:ID` exports the pinned image's
oracle prefix and runs the selected profiles serially: `records`, `long`,
`mixed-synthetic`, `kernel-rss-linux`, and `performance`.
`CMD_RESOURCE_PROFILE` and `CMD_RESOURCE_COMMANDS` narrow the selection.
The wrapper builds the Native resource observer once for the selected resource
profiles, records every completed profile and preserves failures. The
exported reference uses host libraries, so resource observations do not replace
sealed-container upstream comparison.

`performance` invokes the single schema-3 `benchmark/real.json` engine, using
the complete pinned sources in `fixtures/benchmark/real-sources.json`.
Authoritative workload/source counts and the two-window statistical gates are
in [the benchmark guide](../benchmark/README.md) and
[protection policy](../benchmark/PROTECTION.md). There are no generated-input
timing panels or separate command timing pipelines. The wrapper prepares
sources through the internal corpus tool; local timing requires
`CMD_BENCH_CORPUS_ROOT`.
