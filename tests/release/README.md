# Exact-version MoonX acceptance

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
Select `latest` for frozen expectations or `candidate` for the current selection.

`CMD_RELEASE_MANIFEST` selects another manifest, for example the candidate
after its selected versions have been uploaded. The internal release runner
accepts `functional`, `oracle`, `all` and `validate`. The last checks the functional
selection and local module declarations without launching MoonX.
`--command` and `--case` are diagnostic subsets, not full acceptance.

After separately authorized publication and successful acceptance, promote the
coordinates and independent expectations through a reviewed change. Keep
unchanged packages at their existing versions. `timeout` remains local-only.
