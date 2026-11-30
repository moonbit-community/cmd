# Internal public-API system adapter

The rg.mbt system boundary uses the public `moonbitlang/async@0.22.11` APIs and
`moonbitlang/core/env` for process exit. Wasm commands and development tests
use this adapter. The standalone child fixture also uses `moonbitlang/core/env`
for its exit status.

File/stdio reads and writes, directory advancement, metadata times and
user-selected child processes are asynchronous. File identity is `None` when
unavailable. POSIX stdin classification inspects the descriptor through `cli/core/terminal`. Windows stdin classification and terminal-device detection return `Capability::Unavailable(reason)`. Creation time and readlink
text remain explicit gaps. Canonical realpath supports followed-file size and
directory loop checks. OS diagnostics retain their public runtime text.

`Process` transfers stdout through an async memory reader with backpressure,
drains stderr concurrently for the inherited diagnostic API, and waits for the
direct child after EOF or cancellation. This API makes no process-tree claim.
Original system-test names remain in their source files, rewritten for the
released API behavior and portable pure MoonBit child fixtures.

The former WASI preopen rules, fake inode/time/detection defaults and native-only
subprocess restrictions are not current support claims. See the repository's
[rg support record](../../../../docs/compatibility.md#rg-candidate).
