# Command validation

Native observers use `core/async`. The test launcher takes ownership of the child ends of shared pipes. Admission checks treat production imports of either async process or shell package as process access, including aliased imports. Test-only imports stay outside that check.

Use `MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- COMMAND`.
Keep the current PATH toolchain. CI installs MoonBit and its matching core through
the official Unix/PowerShell installers in `.github/actions/setup-moonbit`, with
bounded retries for installer and archive downloads. Setup does not require Nu or
GitHub release assets. The entry discovers the workspace and resolves
its arguments from that root. Moon commands sharing a build directory run
serially. Product acceptance targets Wasm; Native is only for test tools.
All command packages declare Wasm only. The [core package notes](../core/README.md#notes)
list the packages shared with Native tools. Native filesystem observations use
Unix timestamps on all three platforms.
The Native harness uses `moonbitlang/core/env` for exit statuses,
`moonbitlang/core/path` for paths and `moonbitlang/x/crypto` for digests.

The public jq engine runs all 57 frozen evaluation records and the 28 adapter records, including the 3,000-member stable-order input. The jqlog process cases exercise JSONL file input, output before EOF and errors after earlier records.

When metadata and contract suites run together, plain help and version fixtures share a process observation. Each case still checks its own expected bytes and retains its own result. Cases with a custom environment, input or working directory run separately. A large stable stdout can be pinned by its raw SHA-256 digest.

Fixture entries are created in declaration order. Temporary input files use buffered writes and close before the case starts. Windows contract cases share one
PowerShell process for fixed UTC timestamps and wait for each update. The Linux
comparison writes separate candidate and upstream files from the same decoded
literal bytes and sets matching timestamps in one call. Text containing workspace
paths expands separately for each root. Explicit per-file delays retain their order.

Windows link fixtures and the mv link scenario allow 60 seconds for each
read-only PowerShell observation. The runner logs the paths, captured streams,
status and Unix millisecond timestamps for launch, pipe reads, exit and cleanup.
PowerShell records script entry and completion on stderr. A missing timestamp
means the runner did not observe that step. Timeouts and cleanup errors fail
the observation. Command deadlines are unchanged.

## Commands

| Command | Responsibility |
| --- | --- |
| `check` / `check inputs` | Complete type checking, or only standalone scripts and generated data |
| `prepare` / `prepare published` | Build product Wasm and Native execution tools, or release-profile acceptance tools once |
| `test packages` / `test tools` / `test all` | Wasm package tests and Native infrastructure regressions |
| `format --check` | Packages and all standalone scripts |
| `metadata check` / `metadata update` | Verify or regenerate parser, help, README and catalog artifacts |
| `list --command sort` / `validate` | Inspect or validate selection without product execution |
| `functional` | Run applicable workspace assertions and verify complete results |
| `oracle --image sha256:ID` | Prepare and verify the immutable Linux oracle |
| `published` | Validate independent exact published coordinates and expectations |
| `corpus`, `benchmark`, `protect` | [Performance protection](benchmark/PROTECTION.md) with a frozen baseline and two timing windows |
| `resources`, `resource-profiles` | Manual [resource observations](resources/README.md) with sampled and Linux kernel RSS profiles |

Tools default to debug, products and package tests to release. Published tools
use release. Standalone commands build their required tools. Development CI runs `prepare`
first and sets `CMD_TEST_PREPARED=1` for later commands; missing artifacts fail.
Choose a fresh absolute `CMD_TEST_REPORT_ROOT` for each execution. Linux correctness
exports the products, driver and selection before its test stages. The
upstream job checks the commit, toolchain, file inventory and digests before
using them. On a consumer-only retry it can reuse the last producer in
the same run or rebuild expired inputs. A missing current build fails CI.

The driver reconstructs the upstream cases from the selected commands,
including related consumers. A full selection must name every command.
Missing, extra or duplicate case IDs fail before oracle execution.
Diagnostic subsets do not qualify complete development or published acceptance.

## Ownership and assertions

Wasm package tests cover command algorithms. The functional suites run
the release Wasm commands on each supported host, including child commands,
permission boundaries, streaming and cancellation. Native tests exercise
the driver, observers and their failure paths. Linux uses the pinned
upstream image for differential comparisons. [Exact-version MoonX acceptance](release/README.md)
runs manually or after a full publication. Only the generated selection waits
for missing Wasm assets, including a 404 for a selected binary or its checksum.
Resource measurements run manually.

Recursive `chmod --preserve-root` comparisons run the candidate with writes denied and Coreutils in a separate read-only container with all capabilities dropped. The container creates its own root link on a private tmpfs. Each case removes the host fixture link before retaining its report.

Package tests own parser tables, numeric boundaries and private state. Keep
large original corpora in the owning package's `fixtures/`, preserve their independent expected
values, and fail on missing files. Command scenarios own argument mapping,
diagnostics and real file, network, stream and child-process effects. Do not
expose product internals to relocate tests.

The complete Cookie tables run beside `CookieJar`: 58 Wget dialect records,
194 expiry records, 87 date records and 255 Curl/Wget Domain records. These
tests retain original IDs and expectations, use a fixed clock, and assert the
request/save/reload state including row order. Missing or duplicate records
fail. Their full CLI differential remains selectable on Linux under the same
scenario ID; ordinary correctness uses the package tables and real session
events. These implementations and tests live in the commands' private download
packages. Wget's 73 authentication records run through its private option parser
and execution path with an injected environment and in-process loopback peer.
Original status, response bytes and ordered credential/replay observations are
preserved. Four separate CLI events retain host-scoped sessions, binary replay,
refusal and option-error diagnostics. The full 73-case CLI route and its frozen
published alias remain available. Retry, output failure and cleanup retain both
private state regressions and real command events.

Timezone package tests cover TZif v1-v4, literal zero-offset names, fractional
offsets, post-2038 and far-future seasons, rejected DST gaps/folds, truncated
files and retained legacy inputs. Date's TZDIR file case exercises the Wasm
adapter with explicit nanoseconds; existing date/diff contracts retain output
and timestamp formatting. These are compatibility checks, not timing evidence.

| Location | Responsibility |
| --- | --- |
| `../tools/run.mbtx`, `../tools/` | Development entry, generation and CI orchestration |
| `harness/`, `harness/driver/` | Execution, observation, selection and reporting |
| `harness/catalog/`, `cases/` | Current command declarations, identities and cases |
| `scenarios/` | Concrete events and resource lifetimes |
| `fixtures/` | Integration/oracle inputs and independent historical corpus copies |
| `release/` | Versionless release policy, candidate selection and frozen published expectations |
| `../tools/release/` | Candidate generation and exact-coordinate acceptance launcher |
| `benchmark/`, `resources/` | Manual timing and resource programs |

Assertions execute directly. Registration checks inspect the case expectations
and scenario dispatch without generating an intermediate descriptor. The
per-assertion review/descriptor/proof chain,
generated quality/coverage catalogs and assertion-source sealing are retired.
Their historical content is preserved in Git at `aa65c57`. This does not retire
original cases, corpus records, immutable oracle identity or performance baselines.

Before platform filtering the driver checks workspace cases and scenarios
against the runtime index, including aliases, command ownership, platforms
and oracle bindings. Frozen collections can select historical IDs.
Generate a release candidate explicitly with
[`tools/release`](../tools/README.md) when preparing a release; ordinary CI does
not compare this derived version table. Generation never rewrites
`release/latest.json` or `latest-cases.json`.
Published selections reject duplicate IDs, including aliases for the same case.
Diagnostic filters can name both forms and still run the case once.
The same rule covers network, filesystem metadata/umask, tee, mktemp and printf
state events: current registrations select one scenario, and differential mode
uses its candidate observations for assertions and comparison. Published aliases
retain their frozen dispatch routes. Metadata relations compare their documented
selector subset upstream; other relation assertions remain independent contracts.
Shared filesystem events register both find and test as consumers. Read-only
scenario mounts remain read-only in each worker signature, including isolated
metadata directories; incompatible mount layouts still use owned containers.

Upstream selection covers executable source, dependencies, test inputs and CI
execution configuration. Plain documentation and document assets are excluded.
MoonBit `.mbt.md` files remain source because their code blocks are executable.

Every selected case must produce
exactly one terminal result, with explicit platform exclusions; missing,
duplicate, unknown or substituted results cannot pass.

## Reports and lifecycle

Each selected case must report once for the running platform. Only an explicit
platform exclusion permits a skip. A failed local contract invalidates a
passing comparison. The driver records the selection, stage durations and
nonpassing results. `run.json` includes counts and the SHA-256 digest of the
exact bytes written to `summary.jsonl`.

File assertions and retained evidence use the same post-run observation so
reading content cannot change the recorded access time between checks.
Successful temporary fixtures are removed. Network success observations are compacted into one JSONL stream
per scenario, preserving relative paths, file kinds and exact hexadecimal bytes.
The ls hyperlink comparison gives its reference container a fixed hostname and checks the complete file URL. Failures retain raw directories and diagnostics. Compaction reads, writes and
cleanup must complete before the scenario passes.

Results are `pass`, `fail`, `skip` or `infra`. Availability, local contract,
differential comparison and explicit boundary are separate verification kinds.
Missing fixtures, empty required selections, deadlines, uncertain cleanup and
report failures cannot pass. Original expected values never come from candidate
output. Scenarios with shared or unreviewed state remain serial. The `isolated`
case flag records reviewed private directories, servers and process state; those
events use at most four tasks (two in differential runs). Their internal steps
remain serial. Partial child observations remain failures, not fabricated completion.

Fixed timestamp declarations use each contract's private directory and can share
the bounded execution queue. Network, delayed and explicit timestamp-observation
contracts remain serial. The Windows mv link event and sort spill event also use
private directories, streams and child environments, so they join the existing
isolated scenario queue. Fixture-owner UID/GID is prepared once per runner process.

## Oracle and delivery boundaries

Windows byte-stream scenarios use GNU grep, cat and diff from `C:/msys64/usr/bin`.
CI verifies SHA-256 for the MSYS2 diffutils 3.12-1 package and the ripgrep
15.1.0 MSVC release. `CMD_WINDOWS_RG` selects the latter executable locally.
Each scenario retains the version string, exit status and raw stdout/stderr
for a named input file, direct file redirection and a pipe. The ripgrep
scenario also records the different outcomes when stdin is implicit.

`functional` always runs complete applicable correctness. Linux upstream execution
is a separate required job. `ci select BASE HEAD` uses both names of a rename,
command source/test/dependency changes, command case files and the `inputs` paths
on existing case registrations. Changes to the case index, upstream spelling
inventory and generated option table select the commands whose entries changed.
Changes attributed to jq also select its jqlog consumer. Shared or unclassified
execution inputs, unrecognized shared formats and a missing comparison baseline
select all registered differential cases. Each selected command's cases must
agree with the runtime index about which ones require an upstream comparison.
The scenario registration and its JSON case share one execution ID. Pure prose
changes select none explicitly. An affected command without a differential case
requires an explicit `oracle_boundary` in the existing release policy; an empty
required selection fails. These boundaries do not establish parity.

On subsequent PR pushes, CI looks for a successful run on the same PR and
branch with the same base commit and Linux toolchain. It verifies the exact
previous merge tree before using it as the comparison baseline. All changes
since that tree are included, even across failed or cancelled pushes. If that
evidence is unavailable, CI compares the full PR against its target base.
The selection report records the Git baseline and the selected case IDs.

`ubuntu-24.04` aggregates Linux correctness and the required comparison. Missing,
failed, cancelled or unexpectedly skipped dependencies cannot pass. Main pushes
repeat selection and execution on the actual merged commit. macOS and Windows
remain independent required checks. `ci import` rejects incomplete inventories,
changed bytes and mismatched source/toolchain; it never rebuilds candidate tools.

An `expected_files` entry can specify `archive_members` for a newly written TAR or ZIP. Each item gives the member path and hexadecimal payload in archive order. The runner lists and reads the members with a system archiver on both sides. Other outputs retain byte-for-byte comparison. Use a decimal string such as `"size_bytes": "10240"` with the `size` observation to check record padding alongside archive members. Cases that promise specific archive headers can assert the raw `content_hex` separately.

For repeated tar member names or interrupted creation, `tar_records` checks each header's path, type flag, declared size, link target and the payload bytes actually written. The comparison verifies header checksums, block padding and total output length. This works when the last member's payload or the archive end markers have not been flushed.

An HTTP fixture address in text stdin or an environment value starts the fixture server and gives the original process access to the same endpoint. Hexadecimal stdin is passed literally.

The [scenario runner](scenarios/README.md) stages each host policy suite in
a fresh directory. Cohorts use the platform declarations in the case index.
The OpenSSL certificate cohort runs on POSIX and reports a skip on Windows.

Within a differential run, at most two reusable containers own compatible mount
and network configurations. Each invocation has a separate working directory,
environment and temporary directory. The runner observes remaining processes
before reuse. Timeout or cancellation retires the worker. If cleanup cannot
confirm removal, the pool stops lending workers and retains the reservation.
Startup and cleanup errors are reported together. Specialized incompatible container layouts retain the existing owned
single-invocation path, counted separately in run metadata. Frozen published
execution remains supported. No dynamic candidate observation is cached.

Run metadata records driver-observed process starts and container starts;
`ci metrics` records report file count and bytes. Compare these with Actions job
and stage durations, including upstream and gate jobs, when measuring CI latency.
The counters cover the runner's direct launch paths, not arbitrary descendants
inside command oracles or the compiler. Three warm and one cold comparable runs
are required before accepting the CI latency target.

The oracle family remains `pinned-oracle-v1`, with reviewed profile version 5.
Sealing and execution preflight verify the immutable image ID, complete tool
inventory, source/distribution checksums, and the Dockerfile, entrypoint and
inventory script bytes inside that exact image. Inventory stderr must be empty; a missing command
in a shell pipeline cannot be accepted as a successful version check. The build
also checks the Linux amd64 glibc long-double formatting profile used by the
independent printf expectations.

Run this reference environment with an x86_64 Linux kernel. The driver and Docker
daemon need the same fixture paths and loopback network, plus the CI observation
tools and permission to create the registered block-device fixture. Launch the
driver with the same `0022` umask used by CI and ordinary Docker invocations;
explicit umask scenarios retain their own selected masks. Rosetta
binfmt execution and an outer container with separate temporary directories or
network namespaces do not provide equivalent observations. Keep their failed
reports; do not normalize diagnostics or replace frozen expectations to accept
them.

PSL rules and A-label aliases are checked against the pinned libpsl. Complete
Unicode 15 inputs and IDNA generation remain checked by `check`; the independent
normalization corpus retains all 19,074 records. Network corpora retain their
original request, jar, file and authentication expectations.

Required development checks cover Linux, macOS and Windows. Mainline changes
use a PR and actual-main validation. Resource observations and exact published
acceptance run separately from development checks. Historical run claims remain
dated in CHANGELOG and Git; this restructuring does not establish full upstream
parity or formal product performance acceptance.

## CI timing observations (2026-11-09)

The comparable runs below use Moon 0.1.20261104, moonc v0.10.20+65efd5b93,
the refreshed dependencies and identical execution code. The main synchronization
between `08155c7` and `c061759` changes ancestry only. Every run includes 2,129
Wasm package tests, 230 Native tool regressions and all 2,723 registered Linux
upstream comparisons. Functional results are 3,874 passes/37 platform skips
on Linux, 3,871/40 on macOS and 3,253/658 on Windows, with zero failures.

Warm samples verify restored compilation caches on all three platforms and
cached Docker layers. The cold sample explicitly sets `use_cache=false`, skipping
compilation and Docker caches. Times include job setup and reporting; all-gate
time spans the first job start through the last required completion. Runner
minutes sum job elapsed time without billing multipliers. Process counts cover
the harness's direct launches; report sizes exclude the shared build artifact.

| Run | Linux | macOS | Windows | Upstream | All gates | Runner minutes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Warm 1](https://github.com/moonbit-community/cmd/actions/runs/42605039964) | 6:55 | 9:00 | 8:19 | 11:16 | 18:35 | 35.8 |
| [Warm 2](https://github.com/moonbit-community/cmd/actions/runs/42605199782) | 5:55 | 10:06 | 11:14 | 9:24 | 15:41 | 36.9 |
| [Warm 3](https://github.com/moonbit-community/cmd/actions/runs/42607771426) | 8:23 | 8:31 | 11:18 | 11:29 | 20:12 | 39.9 |
| [Cold](https://github.com/moonbit-community/cmd/actions/runs/42605197381) | 8:15 | 9:12 | 11:27 | 18:30 | 27:09 | 47.7 |

| Run | Direct process starts | Containers | Reports MiB | Uploaded MiB |
| --- | ---: | ---: | ---: | ---: |
| Warm 1 | 39,656 | 58 | 61.1 | 3.5 |
| Warm 2 | 39,684 | 62 | 61.2 | 3.6 |
| Warm 3 | 39,684 | 62 | 61.2 | 3.6 |
| Cold | 39,670 | 60 | 61.2 | 3.5 |

The three-platform correctness critical paths are 9:00, 11:14 and 11:18
(mean 10:31), approaching the daily ten-minute target with visible variation.
Full required gates for shared changes remain 15:41–20:12 warm and 27:09 cold;
a uniform ten-minute gate is not established. Affected-command selection reduces
comparison scope, but these measurements deliberately retain the full workload.
The remaining measured costs include Windows functional execution (3:38–5:27),
Windows package tests (2:02–2:43), full comparison (8:27–10:24 warm), and cold
oracle image construction (6:53). Preserve event steps, complete corpora and
cleanup observations when revisiting these costs. The fixture-owner query now
starts `id` twice per differential run, down from 3,968 in the
[preceding warm run](https://github.com/moonbit-community/cmd/actions/runs/42601971893).

These timing samples precede the one-request HTTP fixture correction. The later
[main run](https://github.com/moonbit-community/cmd/actions/runs/42610703482)
passed all package/tool tests and 2,722 comparisons, but its Cookie scenario
observed upstream Wget exit 4 after trying to reuse a connection that the fixture
closed without declaring `Connection: close`. Cookie redirects and authentication
challenge responses now declare closure explicitly; request counts, Cookie
expectations, HEAD output and frozen published expectations remain unchanged.
The failed main run is retained as a failure, not a passing timing sample.
