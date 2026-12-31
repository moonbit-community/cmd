# Mooncakes publication and exact-version MoonX acceptance

## Publish

Open [Publish to Mooncakes](https://github.com/moonbit-community/cmd/actions/workflows/publish.yml)
and choose **Run workflow**. Enter `all` or one module such as `cli/du`.
The default **dry_run** shows the upload order and skips versions already in
the registry. Clear **dry_run** to publish from a `main` commit whose push CI
passed. The `mooncakes` GitHub environment admits only `main`. Its
`MOONCAKES_CREDENTIALS_JSON` secret holds the `cli` account's credentials.
Publication runs queue before planning, so each sees earlier uploads. Previews
run independently. The Actions summary lists every module in processing order.

A full run processes `cli/core` first, then the releasable commands from
`policy.json` in dependency order. Every upload uses `moon publish` in the
module directory. After uploading core or another dependency, the workflow
waits until its exact version appears in the refreshed registry index before
continuing. A single-module run lists a missing dependency and stops. Rerun
the workflow at the same commit to skip completed uploads. A successful full
publication generates its acceptance manifest from that commit's release
policy and runs the selected cases on Linux, macOS and Windows.
When MoonX reports a missing prebuilt asset or a registry 404 for the selected
command's `.wasm.sha256` or `.wasm` file, each platform can retry the same
exact version up to 30 times across the entire run, with a 10-second pause
between attempts. Other failures, including checksum mismatches, stop
acceptance immediately.

Preview locally from the repository root with
`MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- publish plan all`.

## Acceptance

Release selection and startup use separate inputs.

- `policy.json` selects one ID per case for each releasable command. Generation
  resolves aliases and writes the canonical IDs and current module versions to
  `candidate.json`. Repeating one case under two names is an error.
- `latest.json` records the November 28, 2026 coordinates and selects independent
  expectations from `latest-cases.json`. Both files stay frozen across later
  releases, including the [December 14 updates](../../CHANGELOG.md#2026-12-14).
- Startup reads each selected command's `moon.mod` once. The chosen ref fixes the
  exact package versions for all probes and child commands, including when using
  historical expectations. See `resolved-coordinates.json` for the actual targets.

To reproduce an earlier acceptance run, check out its full Git revision.
The selection freezes case data. Stateful scenario implementations, shared
compatibility checks, policy checks and metadata probes come from the checkout.
Pairing historical coordinates with today's driver tests those commands against
today's checks. It cannot reproduce the historical verdict.

## Prepare a candidate

```sh
MOON_HOME="$HOME/.moon-accounts/cli" moon run --target native tools/release -- --generate-candidate --output tests/release/candidate.json
```

Choose a new file, an empty file or an existing candidate. Only a schema 2
candidate can select `../cases/manifest.json`. That marker always refers to the
workspace corpus, even when the output is outside the checkout. Other expectation
paths are relative to the selection file and cannot traverse parent directories.

## Run acceptance

```sh
MOON_HOME="$HOME/.moon-accounts/cli" CMD_TEST_REPORT_ROOT=/absolute/fresh-report moon run tools/run.mbtx -- published
```

The entry builds `tools/release` and invokes the same driver used for
workspace validation. Startup probes and cases run serially. All child
commands use the same exact MoonX coordinates. An unavailable version or
incorrect `--version` response stops the run at the failing coordinate. Case
execution and result accounting begin only after the probes pass.

On Linux, prepare the pinned oracle into the same report root first. The manual release workflow runs the
`prepare published` entry once and shares release-profile tools between oracle
setup and acceptance through `CMD_TEST_PREPARED=1`. It runs the
full applicable suite on Linux, macOS and Windows and pinned comparisons on
Linux. It does not publish or modify committed files.

In GitHub Actions, select [release acceptance](https://github.com/moonbit-community/cmd/actions/workflows/release-acceptance.yml)
and **Run workflow**. Choose the ref whose `moon.mod` versions have been uploaded.
Select `latest` for frozen expectations or `candidate` for the committed selection.
Choose `generated` to reproduce post-publication acceptance from the ref's
release policy, including the wait for Wasm assets, without uploading packages.

`CMD_RELEASE_MANIFEST` selects another manifest, for example the candidate
after its selected versions have been uploaded. The internal release runner
accepts `functional`, `oracle`, `all` and `validate`. The last checks the functional
selection and local module declarations without launching MoonX.
`--command` and `--case` are diagnostic subsets, not full acceptance.

After separately authorized publication and successful acceptance, promote the
coordinates and independent expectations through a reviewed change. Keep
unchanged packages at their existing versions. `timeout` remains local-only.
