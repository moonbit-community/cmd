# Stateful command scenarios

`dispatch.mbt` routes selectable stateful case IDs; `cohorts.mbt` defines
multi-command and permission selections. Both are bound by `cases/index.json`.
The driver owns selection and reporting orchestration, while this package
owns concrete assertions, shared fixture lifetimes and child coordination.

The host policy suite runs in its own temporary workspace. Relative grants
resolve from the staged profiles. Mutation checks use disposable files so
concurrent runs cannot replace one another's inputs. Cohort platform limits
come from the case index. The HTTPS certificate checks use the same POSIX
OpenSSL fixture as the single-command contracts.

On macOS, scenario files live under `work.noindex` so background indexing does
not read fixtures and change their access times. Timestamp assertions remain
exact; the runner neither resets observed timestamps nor disables atime updates.
Other platforms retain the `work` directory name.

Shell sessions, make handshakes, filesystem fidelity and process lifetimes
have separate files. Permission admission, runtime, mutation, process,
network and permission-mode checks are separated by responsibility. HTTP,
HTTPS and proxy cohorts retain their concrete request assertions.

`network/` owns injectable transfer/request scenarios and their observation
regressions. `filesystem/` owns open-stdin move observations, mktemp option
relations and tee output-failure modes. Command-specific assertions belong
here, with private regression tests beside their implementation.

Workspace and published launch adapters execute these same assertions.
Assertions execute directly, without a parallel descriptor or proof catalog.
A passing scenario requires all assertions and owned-resource cleanup to finish;
the driver checks every selected case has exactly one terminal result.
Only completed scenarios report observations. Child exit codes, candidate and
reference timeouts, and cleanup errors are tracked separately. Follow-mode
checks wait for each output marker before mutating the file or cancelling.

Network invocation records are created exclusively. File snapshots exclude
the current intent only when it lives beside the outputs. The reference
subdirectory is reserved only for differential runs.
Successful network observations are compacted into one JSONL stream per scenario
before work files are removed. Each row preserves a relative path, file kind,
exact content as hexadecimal and observed link metadata. Launch identities,
raw wire records, streams, statuses and Linux oracle lifecycle observations
remain inspectable. Failed scenarios retain their original work directories.
