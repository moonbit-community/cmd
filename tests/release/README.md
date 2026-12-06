# Mooncakes publication and exact-version MoonX acceptance

## Publish

Open [Publish to Mooncakes](https://github.com/moonbit-community/cmd/actions/workflows/publish.yml)
and choose **Run workflow**. Enter `all` or one module such as `cli/du`.
The default **dry_run** shows the upload order and skips versions already in
the registry. Clear **dry_run** to publish from a `main` commit whose push CI
passed. The `mooncakes` GitHub environment admits only `main`. Its
`MOONCAKES_CREDENTIALS_JSON` secret holds the `cli` account's credentials.

A full run processes `cli/core` first, then the releasable commands from
`policy.json` in dependency order. Every upload uses `moon publish` in the
module directory. After uploading core or another dependency, the workflow
waits until its exact version appears in the refreshed registry index before
continuing. A single-module run lists a missing dependency and stops. Rerun
the workflow at the same commit to skip completed uploads. A successful full
publication generates its acceptance manifest from that commit's release
policy and runs the selected cases on Linux, macOS and Windows.

Preview locally from the repository root with
`MOON_HOME="$HOME/.moon-accounts/cli" moon run tools/run.mbtx -- publish plan all`.

## Acceptance

`policy.json` owns release selection and support metadata. `candidate.json` is
derived from that policy, current versions and `../cases/manifest.json` through
`tools/release -- --generate-candidate --output tests/release/candidate.json`
(run with `MOON_HOME="$HOME/.moon-accounts/cli" moon run --target native` from
the repository root). `latest.json` records historical published coordinates and
points to the independent frozen `latest-cases.json` expectations. Neither
candidate generation nor acceptance rewrites those published inputs. At startup,
acceptance reads each selected command's current `moon.mod` once and fixes that
exact coordinate for the invocation. The manifest's historical version table
is not a launch input. Missing registry versions and wrong `--version` output
fail without fallback. `resolved-coordinates.json` records the fixed targets.

```sh
MOON_HOME="$HOME/.moon-accounts/cli" CMD_TEST_REPORT_ROOT=/absolute/fresh-report moon run tools/run.mbtx -- published
```

The entry builds `tools/release` and invokes the same driver used for
workspace validation. All product children resolve exact MoonX coordinates;
startup probes and acceptance execute serially. On Linux, prepare the pinned
oracle into the same report root first. The manual release workflow runs the
`prepare published` entry once and shares release-profile tools between oracle
setup and acceptance through `CMD_TEST_PREPARED=1`. It runs the
full applicable suite on Linux, macOS and Windows and pinned comparisons on
Linux. It does not publish or modify committed files.

In GitHub Actions, select [release acceptance](https://github.com/moonbit-community/cmd/actions/workflows/release-acceptance.yml)
and **Run workflow**. Choose the ref whose `moon.mod` versions have been uploaded.
`latest` selects frozen published expectations; `candidate` selects the current
candidate cases. This choice does not override the ref's package versions.

`CMD_RELEASE_MANIFEST` selects another manifest, for example the candidate
after its selected versions have been uploaded. The internal release runner
accepts `functional`, `oracle` and `all`; it has no legacy suite aliases.
`--command` and `--case` are diagnostic subsets, not full acceptance.
Only a manifest explicitly marked as a candidate may select the canonical
`../cases/manifest.json`; other parent-directory paths remain rejected.

After a separately authorized publication and successful exact-coordinate
acceptance, promote coordinates and their independent expectations through a
reviewed change. Keep unchanged packages at their existing versions; timeout
remains local-only. Package publication uses `moon publish` only.

Retired snapshots and tools remain in
[Git at 234f960](https://github.com/moonbit-community/cmd/tree/234f9602347e43bd6d7c86c454489fc3f672c722/tests/release_runner).
The active tree has no overlay manifests, duplicate current-case index,
source-gate wrapper, historical rotation or compatibility launch path.
