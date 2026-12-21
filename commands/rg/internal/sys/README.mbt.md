# System access for rg

The [rg command](../../README.md) uses the public `moonbitlang/core/async` APIs and
`moonbitlang/core/env` for process exit. Wasm commands and development tests
use this adapter. The standalone child fixture also uses `moonbitlang/core/env`
for its exit status.

File/stdio reads and writes, directory advancement, metadata times and
user-selected child processes are asynchronous. File identity is `None` when
unavailable. POSIX stdin classification inspects the descriptor through
`cli/core/terminal`. Windows stdin classification and terminal-device detection
return `Capability::Unavailable(reason)`. Creation time and readlink
text remain explicit gaps. Canonical realpath supports followed-file size and
directory loop checks. OS diagnostics retain their public runtime text.

`Process` transfers stdout through an async memory reader with backpressure,
drains stderr concurrently for the inherited diagnostic API, and waits for the
direct child after EOF or cancellation. This API makes no process-tree claim.

See the [rg compatibility profile](../../../../docs/compatibility.md#rg-profile).
