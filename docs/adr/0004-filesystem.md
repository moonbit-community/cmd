# ADR-0004: Maximum Correct Filesystem Subset

Status: Accepted
Date: 2026-09-05
Updated: 2026-12-20

## Decision

GNU diff’s `--no-dereference` uses the public no-follow kind query for both command-line and nested entries. Resolving a parent directory can establish that two paths name the same entry. Different links can store distinct spellings that resolve to the same target. Comparing those spellings requires a public readlink operation.

Implement each operation's correct subset through released public MoonBit APIs.
Do not infer inode identity from paths, timestamps or content, use rename as
inode-preserving overwrite, or rewrite content to simulate touch. The standard
`core/async/fs` API lacks the identity, raw mode, handle truncation, timestamp-setting,
hard-link and readlink operations required by the boundaries below. Host
observers, private APIs and FFI do not expand the product's capabilities.

`x/fs` 0.5.10 supplies optional file identities on POSIX and NTFS. `mv` uses
no-follow identities to decide equal-time `-i` and `-u` on POSIX. Windows
retains the refusal because the public API cannot verify that the volume uses
NTFS. These path observations do not make a subsequent rename atomic with
respect to the identity check. POSIX `test -ef` follows both final links and
compares the two observations, returning false for a failed path lookup.

`tail -f` keeps the open descriptor after a rename. POSIX `--follow=name`
reopens the path after the configured number of unchanged polls and compares
file identities. A different file starts at offset zero. `--retry` keeps
missing names eligible for reopening. With descriptor following it applies
only until the first successful open. Both async packages expose directory
watchers, but coalesced events cannot count unchanged polls for
`--max-unchanged-stats`. Polling can miss short-lived versions. The public
open API lacks a nonblocking flag. Rotation covers regular files.

Linux `tail --pid` observes each writer through its procfs directory and
drains the open files once more after the last writer exits. This requires
visibility into the writers' PID namespace. A hidden process can appear
absent. Other hosts need a public process-existence query before enabling
this mode.

## Mutation and identity boundaries

GNU `mv --exchange` needs one atomic filesystem operation to swap two directory entries. The public `async/fs.rename` can replace an entry but cannot exchange two entries. The driver resolves operands, backup conflicts, no-clobber, update and interactive decisions. If a swap is needed it returns an error with both paths before changing either entry. Revisit this boundary when MoonBit exposes atomic exchange.

Serve decodes URL paths once and rejects traversal, invalid UTF-8, control bytes
and Windows path aliases before filesystem access. Canonical file/index targets
must remain inside the canonical service root with a component boundary;
only regular files are opened. Each public `static_files.Directory` instance
stores its own immutable canonical root. Sharing a listener or process read
permissions never relaxes the selected instance's containment checks.
Launcher-supplied Wasm policy can separately
grant root-only reads and loopback bind, without writes or outbound connections.
It does not replace URL containment checks when the caller grants broader reads.
Path canonicalization and open remain separate operations. On Wasm,
`Directory::open` and `Directory::remove` keep the original parent across
renames. A relative open can still follow a symlink below that parent.
Neither this API nor the host policy guarantees confinement under concurrent
replacement. Revisit when a released public Wasm API and host support
confined descriptor-relative opens. Require tests for concurrent replacement
of symlinks and ancestors before expanding the claim.
[Serve scenarios](../../tests/scenarios/serve.mbt) test exact file/MIME
responses, encoded traversal, POSIX outside-root links, and restrictive policy.

[Directory removal](../../core/dir/remove.mbt) isolates directory-only removal
on top of `moonbitlang/core/async/fs`. Because `core/async/fs.remove` and
`Directory::remove` also accept ordinary files, `core/dir` checks the
entry kind first (allowing Windows non-recursive removal of links whose
resolved target is an existing directory, while rejecting dangling links so
file symlinks cannot be deleted) and rejects non-directories with `NotDirectory`
before delegating to `fs.remove`. `x/fs.remove_dir` removes nonempty directories
recursively and also does not provide the empty-directory contract required by
rmdir.

For file-only deletion, use `x/fs.remove_file`. This synchronous operation
rejects directories on the tested Wasm host. Sort requires each completed
run to exist. [Incomplete output cleanup](../../core/fsops/fsops.mbt)
accepts an already absent path and checks its type only after a failed
removal. It cannot distinguish two regular files successively occupying
one name. A parent handle alone would not enforce the final entry type.

Before recursive removal,
[tempio](../../core/tempio/directory.mbt) compares the non-followed identity
with the one recorded at creation. This costs two metadata queries per
directory and preserves an unrelated replacement.
Where the filesystem lacks comparable IDs, only the entry type is checked.
Identity reuse and concurrent changes between lookup and removal remain
outside the guarantee. Revisit when removal can require the observed
child identity.

Rmdir's ignore-nonempty policy classifies a failed removal, rather than reading
a directory first and reporting simulated success. The runtime identifies
nonempty directories through the typed `NotEmpty` and `AlreadyExists` errors. GNU's additional
permission/busy/read-only cases are ignored only after observing a real,
non-followed directory with entries. Regular files, missing paths and directory
symlinks retain failure on POSIX. Windows follows the actual public removal
result: [RemoveDirectoryW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-removedirectoryw)
can remove a junction itself while preserving its nonempty referent. The Windows
junction cases assert that distinct platform contract. Parent removal stops on the first failed/ignored child,
and verbose messages precede each attempted syscall. The local removal tests
and tests/cases/rmdir.json assert both status and retained paths; POSIX link
fixtures are platform-scoped. These pathname observations do not eliminate
concurrent replacement races. A general `Directory::remove` cannot require a
directory as the final entry. Revisit with a directory-only relative removal
operation and race regressions.

| Operation | Supported behavior and deliberate limit | Condition for expansion |
| --- | --- | --- |
| cp | New files and directories with --no-preserve=mode follow umask. POSIX symbolic links store the source path. Attributes-only opens preserve existing data. Explicit --remove-destination detaches a single POSIX file or link. | Public mode, cloning, allocation, hard-link and handle resize operations |
| mv | Rename entries with ordered backup/prompt/update effects. Do not delete a remaining source to manufacture success; EXDEV has no copy/delete fallback. Equal-time interactive/older-only cases require comparable entry identities. | Identity and metadata-preserving fallback; link, time, mode and race tests |
| touch | Create missing files; -c skips missing files. Existing timestamp updates refuse without changing content. | Public timestamp setter and preserved-content observations |
| patch | Standard output, dry runs, file creation, `/dev/null` deletion and `-E` removal of a clean empty result. Replace default rejects by rename. Existing content rewrites, named outputs and existing explicit reject files remain unsupported. | Mode-preserving replacement and safe reject identity/truncation |
| sort output | Ordinary sort consumes inputs before truncating an existing target, preserving inode/mode. Streaming merge refuses an existing output. | Safe identity/truncation or a sound alias/late-read-error algorithm |
| split/csplit | Exclusively create pieces; never truncate collisions or remove pre-existing names. | Handle identity/truncation and alias evidence |
| xxd output | Exclusively create outputs; positioned reverse writes are supported. Existing outputs refuse. | Identity/handle/mode operations and backpatch failure tests |

Rm inspects the final entry without trailing separators before recursion.
A symlink there rejects with status 1, including force mode, preserving link
and target. Concurrent pathname replacement remains a handle-relative identity
limit. Final dot/dot-dot and root protection follow [ADR-0002](0002-policy.md).

Interactive ln/mv overwrite refusal, including EOF, returns failure, preserves
paths and continues remaining operands. No-clobber/update skips are successful
no-ops. The last ln -f/-i selector wins. Mv timestamp decisions do not follow
symlinks, including dangling entries.

The ln 0.2.6 and mv 0.2.8 backup repair scans sibling names once and chooses the
version after the highest valid `NAME.~N~`, where N is positive decimal without
leading zeroes. Compare and increment digits as strings to avoid machine-integer
overflow. Existing mode uses a simple suffix only when no valid numbered name
exists; failed directory scans remain filesystem errors. Simple and disabled
modes do not scan. Shared tests cover gaps, malformed names, hidden entries,
directory entries and long versions; CLI cases assert preserved backup contents,
the new destination and source removal/retention. Linux CI compares the gap cases
against the pinned oracle. Name-length limits and concurrent pathname changes
retain filesystem errors and do not establish a handle-relative race guarantee.
The selected mode carries its replacement policy independently of suffix text:
numbered backups, including existing-numbered mode, never replace a backup that
appears after selection. A deterministic private rename injection asserts the
collision error and preserved original/competing contents. Simple suffixes still
replace their previous backup, even when spelled like a numbered name.
Nonliteral sibling basenames are confirmed through the operand-derived backup
path, so actual case/Unicode aliases count without folding distinct names on a
sensitive filesystem. Only larger versions need this extra metadata lookup.
An oversized constructed nonliteral probe cannot name an existing backup;
propagate all other lookup errors and every scan/real rename failure. The
released public `OSError(Int32, context)` exposes the host error code, classified
locally using Linux [ENAMETOOLONG 36](https://github.com/torvalds/linux/blob/master/include/uapi/asm-generic/errno.h),
Darwin [ENAMETOOLONG 63](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/errno.h),
and Windows [ERROR_FILENAME_EXCED_RANGE 206](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-).
Replace these private constants when a released named predicate is available.
Actual Wasm oversized-name tests observe the host code; not-found results remain
distinct from an observed name-too-long result. This is not an error-message
parser or a host implementation of the command. Alias tests observe the volume
before asserting either shared or distinct-name behavior. No timing acceptance
is claimed for the additional metadata lookups.

For ln and mv, a [POSIX rename](https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html)
between hard links to one inode leaves both names in place. If a simple backup
already names that inode, compare the entries without following final links.
Detach only the original name after confirming that the backup is distinct.
Numbered backups still require a fresh name. An empty or multi-component
rename suffix falls back to `~`. Patch can select a custom copy path separately.

Only a failed link creation or rename starts recovery. A failed post-rename
lookup cannot undo a completed move. Restoration uses a non-replacing rename,
so a newly occupied path and its contents survive. Successful recovery preserves
the primary error. A second failure reports both errors and paths.
[Link recovery tests](../../commands/ln/internal/driver/recovery_wbtest.mbt)
and [move tests](../../commands/mv/internal/driver/) cover failed recovery
and cancellation after commit. Path lookups require a caller-controlled tree.
Reconsider stronger guarantees when the host provides handle-relative renames
and a reliable commit result under cancellation.

GNU mv 9.11 preserves an explicit backup at its backup name when a final
`--no-copy` rename fails. On Linux, compare the source and its hard link,
the destination or backup's original identity, mode, content, and mtime across
an actual workspace-to-tmpfs move. Default moves still restore backups on a
failed rename. Metadata-preserving copy and source removal remain open in #143.

Windows Wasm source symlink/junction moves and destination-link backups reject
before prompting or mutation. No-clobber/update-none skips remain; regular
sources replacing destination links without backup have separate positive
tests. Lift the restriction only with a released fixed Wasm host and actual
link, junction, backup and referent tests; a Native fix is insufficient.
Missing link privileges/observers fail the fixture. See
[issue #38](https://github.com/moonbit-community/cmd/issues/38).

## Paths, modes and display

Checksum commands classify manifest lines with invalid UTF-8 as malformed.
Replacing bad bytes with U+FFFD could verify a different existing file.
Opening the original byte path requires a public byte-path filesystem API.

Mkdir validates octal input at its mode boundary with the public integer parser,
retaining ASCII octal digits, optional `0o`/`0O`, arbitrary leading zeroes and the
`0..07777` range before falling back to symbolic parsing. It does not depend on
the workspace-only relocation of `fsops/mode` into `fsops`: the declared
published core 0.9.1 has only the old package export. Independent module checks
must resolve the declared registry dependencies outside `moon.work`; a workspace
check cannot establish standalone candidate buildability. This keeps the
simplified core layout without restoring a compatibility package or requiring
an unrelated core publication. Revisit the adapter when a deliberate release
updates this command's dependency coordinate. Mode tests retain the numeric
boundaries and symbolic interpretation, while filesystem scenarios own effects.

GNU patch 2.8 replaces the default reject directory entry by rename. Stage
its bytes in the destination directory's filesystem, install the completed
file, and keep its handle for later hunks with the same reject name. This
preserves other hard links and symbolic-link referents. An explicit reject
name has different semantics. GNU truncates the existing file with no-follow
and preserves its inode and mode. That case still requires a public operation.

For in-place mismatches, patch stages a copy of the original bytes before
installing the selected backup. This preserves the input and avoids writing
through an existing backup link. Request mode `0600` until the public API
can report the input permissions.

For regular files, symbolic chmod evaluates explicit-class expressions over
the possible initial modes before mutating a path. A fixed result permits
class copies, incremental clauses, special bits and conditional execute.
Expressions whose result depends on the file still require a public mode read.

| Area | Current choice and limitation |
| --- | --- |
| realpath | Public physical resolution; lexical -m/-s and relative-to/base rules. Windows physical modes expand existing 8.3 aliases; lexical modes preserve spelling. Unresolved link targets need readlink. |
| rg | Normalize internal Windows separators, retain drive boundaries and detect followed loops through canonical ancestors. Device identity, redirected-stdout identity, raw invalid-UTF-8 paths and missing creation times remain limits; no invented dev/ino zero. |
| mkdir/chmod | Numeric chmod uses directory identity for root protection and logical cycle detection. Traversal and target mutation follow their respective flags. Linux skips no-follow symlinks. An explicit no-follow change to a macOS symlink requires a public symlink permission setter. Verbose reports use the requested mode until a public permission reader exposes the old mode. Mkdir applies leaf modes and accepts mask-independent omitted-who results. |
| rm | Explicit `-i` and `-I` use operand count and recursion mode. A file prompt authorizes only file removal. The final operation rejects a replacement directory even if the path changed during the prompt. A recursive `--one-file-system` operand can remove files and link entries in its own directory. A nested directory requires a comparable device ID, including for an empty mount point. Opaque file identity distinguishes entries but hides their device. The MoonX host lacks the Preview 1 `path_filestat_get` import. Revisit nested removal when public metadata exposes a device ID. Automatic write-protect prompting needs terminal state and raw permissions. |
| ls | Selected layouts, quoting, ordering and explicit colors use actual metadata. Execute access does not substitute for mode bits; automatic color needs terminal detection. |
| tree | Iterative traversal and postorder totals use actual metadata. Nested links are named leaves. Directory operands reached through a link can be listed. Directory counts, grouping and `-d` recognize links to directories. JSON preserves link type and HTML preserves link color. `-s` and size sorting query the entry itself. Target text needs readlink. macOS directory-size queries may reject. OSC 8 links use a canonical root. Without `--authority`, the host comes from Linux procfs or defaults to `localhost`. |
| mktemp | Secure public randomness, exclusive creation and bounded collision retries establish ownership. No unsafe -u or inferred Windows ACL parity. |
| csplit names | Windows trailing dot/space names reject until verbatim creation, reading, enumeration and cleanup work. POSIX padding remains supported. |
| diff directories | Report FIFO/socket kinds without reading them. Distinct device numbers require public metadata. |
| unlink | Preflight exactly one operand before deletion; directory symlinks are removed as names. |

Mkdir's symbolic creation plan accounts for platform sticky-bit capability:
the selected Darwin +t result is 01777, Linux 01755. Do not add a compensating
setuid/setgid mask. Special-bit comparisons require the same process security
context and an observer permitted to change those bits. The earlier
restricted-versus-unrestricted Darwin comparison was invalid; the
[historical correction](https://github.com/moonbit-community/cmd/blob/c4ea7795b0eb6e6fd6d0dffa0e7709809569bbb1/docs/adr/0004-filesystem.md#mutation-and-identity-boundaries)
preserves its scope. Group-dependent setgid evidence remains platform-specific.

Tree uses the path-size query's no-follow metadata for regular, dangling and cyclic links. The referent kind determines directory grouping and whether an explicit directory operand can be opened. A link encountered below a root stays a named leaf. Displaying the target spelling still requires public readlink support. The command reports its existing boundary for `ln=target` coloring.

## Metadata predicates and parent creation

The pinned GNU Coreutils build lacks SELinux and SMACK support. `mkdir -Z` uses the normal creation label. Each explicit `--context=CTX` warns and creation proceeds. `install` likewise uses default labeling and warns on explicit or preserved contexts. The same GNU build accepts default labeling for `cp` and `mv`. An explicit `cp --context=CTX` warns, and an explicit request to preserve a security context or extended attributes fails. `mv --context` takes no argument. `ls -Z` renders the pinned build's unknown-context marker in each short layout. GNU findutils in the comparison image also lacks SELinux. `find -context` diagnoses a missing operand or disabled labeling when parsed. `%Z` reports an unsupported label lookup per evaluated field, continues formatting and sets failure status. Reading active labels needs a public context getter. Setting or preserving labels on a security-enabled host requires a public MoonBit labeling API.

Find and standalone test inspect file sizes through metadata, never by opening
the file or inventing a fallback size. Find reads link or target size according
to the traversal mode and rounds up using UInt64 thresholds. Standalone test
follows the validated target. Public
ENOTSUP produces an explicit error (find 1, test 2). macOS directory size remains
such a boundary. POSIX trailing separators require a directory before physical
resolution, including the macOS Wasm file-link case.

When following directory links, find compares each directory with its active
ancestors by filesystem identity. Hosts that lack a stable identity use the
resolved directory path. A directory reached through another branch is visited
again. Reference operands use the link mode active where the operand appears.
`-samefile` compares the opaque filesystem identity. Readable regular file and
directory references keep a verified handle open until traversal ends, which
prevents ID reuse after deletion. Physical links, special files and unreadable
references use their path identity. A missing identity reports a capability
error. On Windows the public identity API supports NTFS.

The public file identity supports equality. Linux [procfs](https://docs.kernel.org/filesystems/proc.html) also exposes numeric metadata. For `find`, `tree`, `du` and `stat`, `core/mountinfo` pins a readable file or directory, matches its identity against `/proc/self/fd` before and after reading `fdinfo`, then joins the mount ID with `mountinfo`. This avoids assuming Wasm handles are OS descriptors. Compare [device numbers](https://raw.githubusercontent.com/bminor/glibc/master/bits/sysmacros.h) per starting path. `find -xdev` and `tree -x` retain mount points. `du -x` omits the crossing entry, including a mounted file. Bind mounts of the same device remain traversable.

Physical symlinks and special files use the parent for mount information. Opening them could follow a link or block on a FIFO. This misses independent file mounts. Reject their own inode queries. Hosts without Linux procfs need a public numeric identity and filesystem type API for these operations. Link count, mode and numeric ownership are also missing for `-links`, `-perm`, user and group predicates, `-ls` and `-fls`. `-lname` and `-ilname` can decide non-links, an empty pattern and `*` from the selected entry type. Other link comparisons need the exact stored text. A canonical path loses that spelling. If an inode, mount or link-text comparison is unavailable, skip the rest of that entry’s expression. Otherwise negation or an alternative branch could run an unintended action. Keep output streams open for subsequent entries after a missing inode or mount field.

Find retains the requested stat fields on the first full metadata lookup.
Starting points, directories and successfully followed links reach that point
during the visit. A failed child lookup can leave the type unknown. Name tests
can proceed and the first type or stat test retries against the current path.
Further failures remain eligible for retry with one diagnostic per visit.
Listed non-directory entries can use their type until an evaluated
predicate needs full metadata. A disappearing entry then fails its stat test.
With `-ignore_readdir_race`, ENOENT at that lookup is silent and ENOENT during
`-delete` counts as success. Directory enumeration retains its own error path.
Each evaluated empty-directory query reads names again. An observed enumeration error remains a final failure even if a
later action deletes the directory or resets its listing cache. Actions obey
short circuits and expression order. Postorder cannot
reclassify a parent as newer merely because deleting its child changed mtime.
Prune/delete combinations require explicit depth. Leading `-OLEVEL` selects GNU predicate ordering. Level 0 promotes name, path and regex tests. Level 1 also promotes other cost-free tests. Higher levels consider file type, metadata cost and estimated match rates. The optimizer keeps right-hand compound groups and action boundaries. At levels 2 and higher GNU can exchange unequal-cost pure operands even in a comma expression.

The public timestamp API exposes access, status-change and modification time as seconds and nanoseconds. Formatted find output reads these fields from the entry's stat snapshot. A birth-time `-newerXY` selector reports the pinned findutils diagnostic before opening a reference operand. Time literals keep signed seconds and nanoseconds separately. Relative dates follow the findutils 4.10.0 `parse-datetime` grammar for unit modifiers. Apply year, month and day shifts to the local calendar before adding elapsed hours, minutes and seconds. Month overflow carries excess days into the next month. Calendar forms use the chosen time zone and explicit offsets disambiguate repeated local hours. GNU findutils 4.10.0 formats the missing birth timespec `(-1, -1)` as `-1.-000000010` for `%B@` and leaves other birth fields empty. MoonX matches this profile. `%l` produces an empty field for a non-link. Reading the stored text of a physical link needs a public readlink operation. An evaluated `%l` on such a link reports the path and sets failure status.

GNU find enables optional warnings automatically when its standard input is a terminal. The public MoonBit runtime does not expose that test. `-warn` enables them explicitly and `POSIXLY_CORRECT` keeps them disabled.

`find -D tree,opt,rates` retains argument spellings and annotates the expression during planning. The evaluator records results on those nodes, so skipped branches stay at zero visits. The same metadata requirements drive execution and the trace. Normal searches skip these annotations.

`find -D search,stat` reports traversal decisions and logical metadata lookups. A single lookup can use several MoonBit filesystem operations. `-D exec` records the PID returned by the process API after a successful launch. A failed spawn supplies an error without a PID, so it has no termination line.

GNU findutils 4.10.0 saves a directory descriptor for `-execdir` and `-okdir`. The public process API takes a working directory path. MoonX compares the parent identity saved at the start of a batch with the one seen before launch and refuses a replacement. This leaves a race between lookup and process startup. Use trusted parent directories until the API accepts a directory handle. POSIX rejects empty and relative `PATH` entries. Windows requires an absolute program path because executable lookup can include the working directory. As in GNU 4.11.0, these actions reject `{}` in the program name so that a directory entry cannot select the executable.

`find -ok` and `-okdir` read byte-oriented C-locale replies and give each child the null device. GNU findutils 4.10.0 closes the child’s input descriptor on Linux. The public process API offers `Empty` and input redirection, with no closed-descriptor input mode. A root list on standard input conflicts with confirmation. Linux and macOS expose the inherited input through `/dev/stdin` or `/dev/fd/0` for comparison with a named list. The list reader exposes its path for this check. Replacing the name concurrently can change the identity observed. Windows lacks an equivalent public descriptor identity query.

Find reads NUL-separated starting paths as traversal advances, so `-quit` can finish with unread records. Public filesystem operations accept MoonBit strings. An invalid UTF-8 record is diagnosed by source and record number, traversal continues with later records, and the command exits with status 1. Opening arbitrary byte paths requires a public byte-path API.

Named print actions open their destinations during expression parsing. The identity of the opened file lets different pathnames, including hard links, share a buffered writer. The `\c` format escape flushes that writer before the next action runs.

Age and used predicates follow the fixed GNU 4.10.0 window definitions and
finite binary64 input grammar, with signed 64-bit second bounds. Nonfinite and
out-of-range C conversions are not a portable contract. The current public
startup clock is millisecond-based; file timestamp nanoseconds are retained.
The a/c/m reference matrix uses distinct fields and ordered real ctimes, and
persists raw observations outside successful fixture cleanup. A local contract
or numerical vector does not substitute for immutable Linux differential runs.
Create its files in the reverse order from later metadata changes, so birth time
cannot masquerade as status-change time. Windows records CreationTime separately
as a negative control, queries real NTFS file IDs/hard-link lists and retains
attributes/ACLs without calling them POSIX permission bits. Missing required
host setup or observation fails infrastructure; host utilities never implement
the product predicates.

The Native observer reads Unix seconds and subsecond nanoseconds from
`core/async/fs.Timestamp` on every host. The pinned Wasm host also uses
[Unix time](https://github.com/moonbitlang/moon/blob/940aa18df6db921386e87e16fa94b84fa267864b/crates/moonrun/src/filesystem/job/stat.rs#L246).
Fixed .NET UTC setup and readback, the current clock and 24 Windows Wasm
age controls distinguish old, future and fresh timestamps. Relative comparisons
alone cannot detect a shared epoch error.

The stateful contracts in `tests/scenarios/filesystem_{predicates,special,time,
precision,windows,unreadable}.mbt` retain original modes, identities, timestamps and effects.
Sparse fixtures above 2 GiB retain allocation and sentinel receipts outside the
large payloads. POSIX socket, character and block nodes have actual positive and
mutually exclusive negative controls; the socket is an inode left after its
owned setup process has stopped, not a live-listener claim. These node fixtures
do not apply to Windows. Windows executes ordinary-file negatives and its own
file-link, directory-link and junction controls. The Linux immutable oracle is
an additional execution gate; generated definitions do not establish acceptance.
Unreadable size fixtures require real mode 000 and failed read-open, exercise
empty/full positive and negative controls, and compare original metadata before
observer-only permission restoration and exact retained-content checks. Protected
restoration also runs on failure so owned fixtures cannot block artifact upload.
The error-order fixture pins the denied link's atime in 2099 and verifies it
after observer readlink/follow before taking the baseline. This stabilizes
relatime observations; it does not claim that link access preserves atime on
every mount. Exact GNU diagnostic expectations retain the invoked
`/oracle/bin/find:` prefix without stripping actual error output. The first
[PR validation failure](https://github.com/moonbit-community/cmd/actions/runs/42437838515)
is retained and is not acceptance evidence.

Same-second precision fixtures admit only actual equal seconds and strictly
ordered nanoseconds in range. Wall-clock start estimates cannot establish that
condition: the first [actual-main run](https://github.com/moonbit-community/cmd/actions/runs/42441153813)
observed writes across a second and failed before invoking either product or
oracle. Preparation now records at most eight real timestamp pairs within a
10-second total deadline; only a pair failing the metadata condition may cause
another preparation. I/O, observation-write and cancellation failures propagate.
Exhaustion remains infrastructure failure. The six test and two find calls run
once after admission, followed by the original metadata/content preservation
checks. Private injected regressions check preparation control flow only; actual
CLI evidence always comes from real filesystem writes and timestamp readback.

Standalone test applies its one-through-four-argument rules before recursive
parsing. Its missing-operand time comparisons intentionally differ from the
shared shell's subset. Integer comparisons accept signed 64-bit decimal with
an optional sign and surrounding ASCII whitespace; radix prefixes, separators
and internal whitespace reject. GNU's unbounded integer range remains outside
this profile. Unary `-a` and find's uppercase size `K` remain named
project extensions. Public access checks are not raw permission observations
and do not establish differing real/effective-identity or ACL parity.

Mkdir checks public write/search access after creating each new POSIX parent.
A failed check reports capability status 2 and retains already-created parents;
later operands are attempted. It cannot safely reproduce GNU's owner-bit
adjustment without raw mode/umask, and does not guess a chmod mask. Access may
succeed under elevated privileges or ACLs even when the raw owner bits differ;
success therefore does not establish complete GNU parent-mode parity. Windows
explicit numeric and symbolic modes reject before creation, while all-existing
`-p` operands remain no-ops. Reopen the permission boundary with public mode or
umask operations and independent parent/leaf, ACL and privilege observations.

## Verification and reconsideration

Use relational link/metadata assertions, fixed timestamps and observations
before reads that can change atime. Missing required observers fail. Keep
positive operations, conservative rejections and partial effects distinct.

Reopen a boundary only with its public capability or a sound algorithm and
applicable Wasm-host, alias, mode, error-order and pinned-oracle tests.
[Compatibility](../compatibility.md) owns command support details.
Implementation and regressions: [fsops](../../core/fsops/),
[filesystem scenarios](../../tests/scenarios/scenario_filesystem.mbt).

## Filesystem command profiles

GNU coreutils is the reference for stat, du, df, readlink, install and truncate. `truncate -o` scales the requested size by the destination’s preferred I/O block size (`st_blksize`). Zero units and skipped missing files have defined results with the public APIs. Other nonzero block requests are rejected before opening the output for writing. Revisit when file metadata exposes the preferred I/O block size.
Stat reads entry kind, size and timestamps. The no-follow size of a POSIX
symbolic link includes the bytes of its stored target. Linux can also return
directory sizes. MoonRun on macOS reports that operation as unsupported.
GNU du includes regular files and symbolic links in apparent bytes. Directory
entries contribute zero bytes and one inode each. Du traverses directory
trees and uses x identities for POSIX duplicate suppression and cycle checks.
Windows directory walks require physical traversal and explicit link counting.
The starting operand is depth zero. `du -d N` limits the records written while traversal still measures every descendant. `du -b -d 2` reports logical bytes and `du --inodes -d 2` reports entry counts. Default `du -d 2` needs each entry's allocated block count (`st_blocks`). Logical length cannot supply this value for sparse files. GNU `du -x` compares the device of each included child with the root device. This also applies to mounted files. A command-line operand needs no such comparison. Linux procfs supplies these numbers for accessible entries. On other platforms, reject directories with included children before adding them to the grand total and continue with other operands.

MoonBit filesystem paths are strings. `du --files0-from` preserves a leading UTF-8 BOM as part of a name and diagnoses records containing malformed UTF-8, then continues with representable names. Exclusion patterns can match the encoded filename bytes. Raw path operands require a public byte-path interface. The `strings` argument parser uses UTF-8 strings. A response file containing malformed UTF-8 before its first NUL produces a diagnostic during expansion.

`stat %i` uses the verified inode. `%d`, `%D`, `%Hd` and `%Ld` use the mount device and its major and minor components. Formatted `stat` timestamps and `du --time` use the public access, modification and status-change timestamps. `stat --cached=always` and `never` need control over attribute-cache policy. Default and terse `stat` records also need mode bits, numeric file identity, ownership and allocated blocks. The device number of a block or character special file needs `st_rdev`.

Linux df obtains mount device numbers and visible paths from `/proc/self/mountinfo`. It can select a GNU-style mount label for a bind-mounted pseudo-filesystem and display the original operand in `--output=file`.

GNU sed in-place editing replaces the input while preserving its numeric ownership and permissions. The public API does not supply these operations. `sed -i` rejects before creating a replacement or backup, including when `--follow-symlinks` is present.
Capacity requires a public filesystem-statistics operation. Updating the times of an existing file with `touch` needs a timestamp setter. `touch -h` additionally needs that setter to address the link itself. Reading numeric permission bits is required to reproduce `ls -l`, Dired long listings, relative `chmod` and mode-preserving `cp`. Formatting switches for timestamp styles or size units cannot supply missing metadata. GNU ls hyperlinks to dangling links need a public readlink operation to form the target URL. Existing links use their resolved paths, and systems without a public hostname reader use an empty file URL authority.

Gzip reads the basename of each named operand and the modification time from its open regular-file handle. Linux and macOS can also inspect a redirected stdin descriptor. Windows has no public operation that gives the timestamp of the inherited input descriptor. MoonX does not expose the Preview 1 `fd_filestat_get` import. Default compression stores zero there and an explicit `-N` on stdin reports the limitation. Verbose stdin listings there use the selected stored time when present, otherwise the last available time, initially zero. Recursive gzip traversal reads names from each open directory and closes it before visiting the children. A named-file replacement also needs permission bits, ownership and a timestamp setter. An eligible recursive input reports that boundary before creating an output or removing the source.

Keeping the input with `gzip -k` or `gunzip -k` still requires copying the input metadata to the new sibling. Until the public Wasm file API can set those attributes, the command reports the limitation and leaves both paths untouched. With `-c`, the caller owns the destination and the stream can be written directly.

The same metadata boundary applies to overwriting a named destination with `-f`. Forced stream decompression can copy raw input directly to standard output without changing either named file.

Gzip can synchronize inherited regular-file output through `/proc/self/fd/1` on Linux and `/dev/fd/1` on macOS. File data is synchronized on a separately opened handle and the original output position is preserved. The public Windows API exposes the standard output descriptor but cannot borrow it as a synchronizable file or identify its kind. A public inherited-handle synchronization operation would permit Windows data processing with `--synchronous`.

Readlink and realpath share the [component resolver](../../core/pathresolve/resolve.mbt).
Following [GNU canonicalization](https://github.com/coreutils/gnulib/blob/master/lib/canonicalize.c),
trailing separators require a directory when the leaf exists and do not turn
a missing leaf into a missing parent in all-but-last mode. A resolved pathname
answers canonicalization queries. Relative and dangling link text requires
a binding that returns the bytes from the runtime. The released Preview 1
peter-jerry-ye/wasi wrapper returns the byte count as a string. Its raw public
wrapper frees the temporary output buffer without copying its contents back.
Preview 2 filesystem interfaces require a different host import namespace.
Hard-link creation and changing owners or groups also lack released callable
operations on the supported MoonX host.

Install opens the regular source before detaching an existing destination and creates the replacement exclusively. A directory link can be followed as a target directory or replaced as a leaf under `-T`. For regular files with matching identities, install and cp compare the containing directories and entry names before detaching a distinct hard link. Install refuses to detach the source symlink itself. Only explicitly numbered backups permit overwriting a destination installed earlier in the same invocation. Install checks the simple name for source aliases even in existing mode. It uses the shared version allocator but keeps the POSIX hard-link rename result so that exclusive creation detects a collision. Recovery can replace a partial copy only after exclusive creation succeeds. A failure applying the final mode leaves the completed copy and its backup in place. POSIX mode setting and replacement require a caller-controlled destination tree.

[GNU install](https://github.com/coreutils/coreutils/blob/v9.11/src/install.c)
checks permissions, ownership and contents before skipping a copy. MoonX can
prove a difference with the size or with positioned reads, leaving the source
cursor ready for copying. Equal bytes cannot prove equal metadata. In that
case `-C` rejects the operand before backup or removal. Revisit with public
mode, uid and gid readers. Debug output describes the buffered copy path.

Install and chmod share the octal and symbolic grammar in `core/filemode`.
Install evaluates from zero with a zero umask. An existing directory requires
a complete ordinary mode or a no-op. A full assignment applies the requested
bits directly and cannot retain unmentioned set-ID bits. Partial updates need
a permission reader. Owner, group and file time changes need public setters.
Stripping requires a supported binary rewriter. Until then these operations
fail before parent creation or replacement.

Truncate can open a path with truncation to zero.
A positioned last-byte write extends a regular file when the caller controls
concurrent writers. Arbitrary shrinking, or zeroing an already-checked handle
after a relative-size calculation, needs a handle resize operation.

Curl holds a named ETag output open across redirects and trailers. A positioned write overwrites or extends the same regular file even after a rename. A shorter tag requires truncation of that handle. Curl rejects this write with status 23 before changing the file. Revisit when the public filesystem API can truncate an open file.

GNU cp checks source metadata before removing the destination, then opens the
source and creates the destination exclusively. Distinct hard links can be
detached. When both names resolve to the same regular inode, the parent
identity and directory entries distinguish a second name from alternative
spellings of the same name. The latter refuse before removal. A symlink
source followed to its own symlink destination can disappear between removal
and open. A missing source before removal preserves the old destination.
The caller must control the destination namespace throughout the operation.

`cp -s` can store the source operand directly. On POSIX, `-sf` stages a link
beside the destination before renaming it into place. Copying a source link
verbatim still requires a public readlink operation. Creating and preserving
hard links needs a hard-link creation API. Directory traversal checks both
passes against the same link policy. Linux `cp -x` compares device numbers
for directories using procfs. The public host interface lacks portable
device numbers for this comparison.

`cp --attributes-only` can open an existing file without truncating it.
The mode reader and ownership and time setters remain unavailable. For
`--sparse=always`, positioned writes omit zero blocks. A final zero byte
sets the length of a trailing hole and may allocate one extra block. Source
allocation and extent queries would allow automatic hole detection. Without
a clone operation, `--reflink=auto` falls back to buffered copying and a
required clone fails before removal.

Relative symbolic links use the resolved source and the physical parent of the new link. An unresolved source link requires its stored target text, so `ln -sr` reports the `readlink` boundary before moving or removing an existing destination.

## Archive members

Archive edits and explicit regular-file replacement use a private staging
directory on the destination filesystem. Tar retains the original block
ranges of unchanged entries. ZIP retains validated local records and
rebuilds the directory offsets. The replacement is renamed only after the
new data and any requested backup have been written. The replacement
requests mode 0600 because the public API cannot read the original mode.
This changes the directory entry and leaves other hard links intact.

Tar can preserve directory enumeration order or sort names by their encoded bytes. The public directory API exposes entry names and directory status. File identities support equality. Sorting multiple children by inode requires a numeric inode or a directory-entry ordering API.

GNU tar and Info-ZIP zip/unzip provide the operation and byte references on Linux.
Linux, macOS and Windows run the same Wasm command modules. The tar reader
checks header sums, sizes, padding and termination. Uncompressed listings
read headers sequentially, skip member data in bounded chunks and track
64-bit block positions. The reader retains selected metadata for output and
keeps a 64 MiB budget for headers and extension bytes. Operations that need
payloads or a second pass retain the bounded archive image. The standard gzip and ZIP
codecs check compressed data and ZIP checksums within the 64 MiB budget.

Tar creation starts from deterministic header values. The public file API
does not provide portable owner lookups or a full source mode. Explicit
IDs, names and modes affect archive headers only. Collection supplies source
times in member order for clamping and detailed creation listings. This
keeps repeated names distinct across directory changes. Revisit the defaults
when portable ownership and mode queries are available.

Zip previews enumerate names and sizes without opening payloads. Date selection and header generation share the local DOS timestamp conversion. The bounded ZIP32 writer checks input and converted payload sizes separately. It calculates CRCs after line conversion. By default, Store replaces Deflate when compression saves no space. Forced descriptors keep the chosen method. The writer retains per-entry metadata until comments are available and then writes the central directory. The ZIP APIs do not expose precompressed insertion or timestamp setters. ZIP BZip2 encoding requires another codec. File ownership and permission restoration depend on filesystem APIs.
Unzip reads the central directory by offset in regular files and buffers streamed archives within the same limit. Listings and archive comments need only directory metadata. Member filters run before payload reads. Basename extraction validates original paths before discarding directory components, and extraction finishes validating selected contents before creating files.
ZipInfo and automatic text conversion read the creator version and internal attributes from the validated central directory. Name conversion precedes matching. Control characters are quoted only for display. The codec verifies raw bytes while the output adapter normalizes line endings across chunks, keeping CRCs and size limits independent of text conversion.

The public async filesystem supplies directory enumeration and exclusive file
creation. A member can supply regular-file bytes or a directory. Tar can
explicitly apply the low nine mode bits to a regular file. Ownership,
timestamps and special permission bits are never restored.

Extraction validates selected names and types before filesystem writes. Names
must be portable relative paths. Existing parents must be directories when
queried without following links. New files use exclusive creation. The caller must
control the destination tree during extraction because pathname checks and
opens are separate operations. A writer closes and removes its incomplete new file on error or cancellation. Once writing succeeds, the file remains even if subsequent reporting fails. A replacement checks the input archive by file identity with a canonical path fallback. It streams any requested backup into staging and installs it without overwriting another backup. Only then does it replace the destination. The two renames are separate, so a completed backup can remain if replacement fails. Handle-relative no-follow opens would allow extraction in a
concurrently modified tree.

Tar keeps a member’s relative spelling separately from the checked source path. An already archived regular-file path can supply a ustar hard-link header when another operand names it again. Distinct hard-linked pathnames can still be stored separately. With `--hard-dereference`, tar reads the payload at each occurrence of a regular file. POSIX archive creation can read backslashes and control characters in UTF-8 source names. Windows treats names unavailable as literal components as missing. Unquoting can produce arbitrary bytes for member selection. Opening non-UTF-8 source paths would require a public byte-path filesystem API.

Listing and extraction apply the same filesystem limit if a matched member requires opening a non-UTF-8 `-C` directory. An unmatched operand can leave that directory unopened.

Tar resolves GNU and PAX member names before matching or planning disk writes.
Extension headers and volume labels never become extraction targets. PAX
creation omits source access and change times because the archive collector
provides only modification times. Preserving those fields would require
portable metadata from the filesystem API.

Tar reads list contents as bytes and preserves them for member matching and diagnostics. Opening a named list or collecting a listed source still requires a UTF-8 filesystem path. Repeated list files are identified by the filesystem's opaque identity where available, with canonical paths as a fallback.

During creation, tar checks cache signatures in regular files. A custom marker can also be a directory. A marker copied into the archive follows the same relative member-name checks as other children. Nested marker paths require directory parents without symlink traversal. Opening a non-UTF-8 marker named by a member list requires a byte-path filesystem API.
