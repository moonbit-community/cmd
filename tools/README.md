# Development tools

Run `MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- COMMAND`
from the workspace. Keep Moon commands sharing a build directory serial.
The entry resolves repository paths and requires fresh absolute report roots.
See [command validation](../tests/README.md) for execution and result contracts.

Standalone scripts that use `moonbitlang/x` pin version 0.5.10. The benchmark
launcher forwards the child process status through `moonbitlang/core/env`.
`idna.mbtx` and `public_suffix.mbtx` retain the external `async/shell` API for
bounded subprocess capture with text input and deadlines. `publish.mbtx` uses
it for registry queries and uploads. The other scripts use `core/async` directly.

`metadata check|update` owns generated option artifacts. Each command declares
its options in `options.json`. The table kind selects `@args` for core option
specifications or `@argparse` for flag and option arguments. The generator
preserves order, repeatability, attached-value rules and custom adapters. Help layout
is stored separately from the README wording so historical output remains
stable. Custom validators and option precedence stay in command code. Generated
catalog IDs retain their existing semantic bindings and do not establish
upstream compatibility. The generated catalog includes the common `help` and
`version` IDs. Both modes require every spelling pinned in
`tests/fixtures/oracle/option-spellings.json` to have a declaration, including
aliases. [Upstream options](../docs/upstream-options.md) lists the references
and counts. Runtime limits remain in the compatibility guide.

Write the summary, examples and notes using the
[command README template](../docs/readme_template.md). Inside each README,
the generator replaces only the region between the `BEGIN GENERATED OPTIONS`
and `END GENERATED OPTIONS` comments. Set `readme_options` in `options.json`
to select common option IDs. Rows follow declaration order. Omitting the
selection includes every option. The selection leaves parser tables, help
output and catalog bindings unchanged.

Regenerate artifacts after changing option descriptions or the selection,
then verify them from the workspace root.

```sh
MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- metadata update
MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- metadata check
```

Command versions come from `moon.mod`. Each driver's `moon.pkg` uses
`dev_build` to pass the module manifest to `moonbit-community/gen_version@0.0.3`
and generate `version.mbt`.
The generated constant ships with the source for published builds; edit the
module version rather than this file. Runtime commands do not read metadata.
There is no separate source-text version check or architecture/naming scanner.

`release/` owns candidate generation and the serial exact-coordinate launcher.
The test driver handles [prebuilt asset retries](../tests/release/README.md#publish)
before starting the selected cases.
Its tests live beside the tool. Frozen release inputs remain in
[`tests/release`](../tests/release/README.md). No tool publishes packages as a
side effect of preparation, validation or an ordinary push.

Generate the current candidate when preparing a release. The output can be
a new file, an empty file or an existing candidate.

```sh
MOON_HOME="$HOME/.moon-accounts/cli" moon run --target native tools/release -- --generate-candidate --output tests/release/candidate.json
```

Ordinary development CI validates the registry during actual test execution.
It does not regenerate and compare the release candidate as another gate.

## Tool responsibilities

| Tool | Responsibility and caller |
| --- | --- |
| `run.mbtx` | Public dispatcher for checks, builds, tests and manual workflows. |
| `ci.mbtx` | Select upstream cases against a verified PR tree or the event base, hand off prepared Linux artifacts from the current run, and summarize report size. |
| `metadata/` | Generate and check option tables, help, README sections and catalog metadata. Linux runs it through `check inputs`. |
| `release/` | Generate candidate coordinates and launch exact-coordinate MoonX acceptance manually or after a full publication. |
| `publish.mbtx` | Plan exact-version uploads and record each decision in the Actions summary. Full runs start with `cli/core`. See the [release guide](../tests/release/README.md#publish). |
| `oracle.mbtx` | Stage the Dockerfile, entrypoint and version script, seal the profile for the selected image and verify its PSL for Linux comparisons or published acceptance. |
| `public_suffix.mbtx` | Generate/check the pinned PSL table and compare it with the oracle. Called by `check` and `oracle.mbtx`. |
| `idna.mbtx` | Generate/check pinned Unicode IDNA tables. Called by `check`. |
| `corpus.mbtx` | Prepare hash-pinned genuine benchmark sources; optionally download them. Called manually or by resource profiles. |
| `benchmark.mbtx` | Build the Native benchmark and correctness tools, then launch the generic timing engine. Used by `run.mbtx benchmark` and the manual performance profile. |
| `protect.mbtx` | Preserve and compare old/new Wasm artifacts using the registered performance workloads. Manual entry. |
| `resource_profiles.mbtx` | Set up Linux reference tools and dispatch selected resource/timing profiles. Called by the manual resources workflow. |
| `performance.mbtx` | Run the real-corpus timing suite and record its complete verdict. Called by `resource_profiles.mbtx`. |

The one-time jq and HTTP collectors used for issue #34 and the October 2026
grep literal-planner resource launcher are retired. Their source is preserved
in [Git at c35e7c1](https://github.com/moonbit-community/cmd/tree/c35e7c1aff0e5b976473ae3664106df8f86c79ad/tools).
Captured independent expectations and product regressions remain active.
New reference captures belong to the work that needs them, rather than permanent
CI entry points after that work is complete.

`run.mbtx` launches workspace and published acceptance directly, including timing
and failure reporting. `prepare published` builds the release-profile driver and
launcher once; `CMD_TEST_PREPARED=1` reuses them for oracle setup and acceptance.
Resource profiles build their Native observer once before the selected runs.

Development CI relies on warning-denying builds and tests for product/tool type
checking. Linux additionally runs `check inputs` for standalone scripts and
generated data; local `check` still checks the complete workspace. The metadata
generator runs and tests on Native, with no unused Wasm executable or duplicate
Wasm tool tests. Linux exports
its prepared artifacts before package and functional tests. The upstream job
waits for the latest producer attempt's artifact, then prepares the image and runs comparisons
while correctness continues. The workflow expression combines both job results
without another toolchain installation. Only main saves compilation and Docker
caches; other branches may restore them.
An unlisted Linux producer keeps the consumer waiting. A completion time
before the attempt started identifies a reused job. Only then can a consumer
look back to an earlier producer in the same run. If that producer's artifact
expired, the consumer rebuilds this revision. A completed current producer
without its artifact fails the job. Import checks source, toolchain and
artifact bytes before execution.
Report artifacts also include the run attempt, so retries preserve earlier
diagnostics without colliding with immutable artifact names.
When the differential step fails, CI packs its reports into `differential.tar`
to preserve fixture names that the artifact service rejects, including newlines.
