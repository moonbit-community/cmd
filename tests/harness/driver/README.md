# Workspace Wasm and published command driver

The Native driver executes either prebuilt Wasm commands or exact published
MoonX coordinates through one shared command launcher. It does not build
commands, fall back to Native products, or substitute host tools for products.

| Suite | Contents |
| --- | --- |
| functional | Metadata, compat, contracts, stateful scenarios, policy and bounded stress correctness |
| metadata | Standalone help/version and existing metadata aliases |
| compat | Catalog, environment, child-command composition, streaming, tail and network cohorts |
| contract | Applicable JSON assertions and explicit rejection boundaries |
| scenarios | Persistent input, filesystem, process and network interactions |
| policy | Wasm/MoonX permissions and supported platform boundaries |
| stress | Bounded output and streaming correctness; no resource sampling |
| oracle | Pinned Linux upstream comparisons |
| all | Functional checks and pinned upstream comparisons |

The default is `functional`. Product execution uses Wasm only; backend switches,
pairing modes, `--stress` and historical suite aliases are rejected. Use
`--suite stress` for a focused stress selection.

```text
MOON_HOME="$HOME/.moon-accounts/cli" moon build --target native --deny-warn tests/harness/driver
MOON_HOME="$HOME/.moon-accounts/cli" moon build --target wasm --release --deny-warn
MOON_HOME="$HOME/.moon-accounts/cli" ./_build/native/debug/build/mooxCLI/cmd-tests/harness/driver/driver.exe --suite functional --report-dir test-reports/functional
MOON_HOME="$HOME/.moon-accounts/cli" ./_build/native/debug/build/mooxCLI/cmd-tests/harness/driver/driver.exe --suite contract --command sort --list
```

`--wasm-root` changes the prebuilt artifact directory. `--manifest` changes the
case index. Repeat `--command` and `--case` to select diagnostics; unknown and
empty selections fail. Choose a fresh `--report-dir` for each run. The driver
creates report files exclusively and writes `run.json` last.

Independent cases run with four jobs by default. Private fixtures with fixed
input timestamps can overlap. Network cases, delayed cases and cases requesting
time observations run serially. Only applicable cases start HTTP or HTTPS
servers. Reviewed isolated scenarios use up to four jobs, or two in upstream
comparisons. Other scenarios run serially.

`--published-manifest FILE --moonx PATH` selects the expectation set. Each
command's current module fixes its exact coordinate, including related commands.
Startup probes run serially before any case starts. A failed probe reports the
coordinate and stops the run at the `published-resolution` stage. After startup,
each selected case must produce exactly one result. See [release acceptance](../../release/README.md).

Linux `all` checks a contract and its matching upstream comparison using one
candidate invocation when both share the same fixture. Stateful comparisons
retain separate fresh fixtures. `--oracle-image` and `--oracle-profile` must
identify the fixed reference. A missing reference or a deadline in the
reference process is an infrastructure error. A candidate deadline is a test
failure. The driver records the failing stage independently of diagnostic text.

Local assertions and differential comparison can use the same file snapshot
when both need the same bytes and metadata. Separate observations preserve
archive member comparisons, unreadable inputs and raw file identities.

On an assertion failure the driver keeps the fixture, exit status and both
output streams. A deadline preserves partial output and waits for the direct
child to exit. Descendants that inherited handles can outlive that child.
Container comparisons additionally retain the existing owned-container cleanup
protocol. Report writing failures remain failures; no audit or source sealing
is needed to report actual execution.
