# Agent CLI protocol (version 1)

Machine mode is explicitly selected by `--json` as the first argument.
Existing human commands, their output and exception behavior are unchanged.

```sh
raco waybill --json capabilities
raco waybill --json verify FILE SIZE SHA256
raco waybill --json download HTTPS_URL FILE SIZE SHA256 MAX_BYTES
raco waybill --json download HTTPS_URL FILE SIZE SHA256 MAX_BYTES --ca-file PEM_FILE
printf '%s\n' '{"schema_version":1,"command":"capabilities","args":[]}' | raco waybill --json request
```

Discover supported operations before invoking them. Only commands
advertised by capabilities are supported in machine mode. The request
transport accepts one JSON object through EOF, at most 65536 bytes, with
exactly the keys `schema_version`, `command`, and `args`. Schema version is
the integer 1; command is a string; args is an array of strings corresponding
to positional arguments. Close stdin after sending the request. Nested
request commands, unsupported operations and extra fields are rejected.
The request cap bounds input bytes, not elapsed stdin read time.

A successful response is a single JSON object followed by a newline:

```json
{"schema_version":1,"ok":true,"result":{"command":"verify","verified":true,"size":3}}
```

A failed response has an error object rather than a result:

```json
{"schema_version":1,"ok":false,"error":{"code":"digest-mismatch","operation":"verify-artifact!","http_status":null,"retry_after":null,"retryable":false}}
```

The process exit status is 0 on success, 2 for invalid requests, 3 for
structured transfer, envelope verification or directory-integrity failures,
and 4 for other operational failures. The capability field
`exit_codes.transfer_failure` retains its version-1 name and numeric value
3 for compatibility; it also covers the newer verification failure
families. Consumers must inspect `error.code` before deciding whether
an operation can be retried. Transfer
error codes are the library reason symbols rendered as strings. HTTP status
and Retry-After are null when absent; an unusable Retry-After is "invalid".
Retryability describes the library classification, not permission to retry
or the caller's remaining delay budget. Unclassified operational failures
use code "operational-failure". Raw native exception messages, URLs and paths
are deliberately not serialized. A process interruption, startup failure,
or broken output pipe can prevent a response; handle that separately.
Do not depend on object key order.

Download uses the same authenticated size/digest checks and publication
semantics as the library. Machine-mode connection/header, stall and total
network deadlines are 10, 60 and 1800 seconds. No retries are automatic.
The caller must authenticate metadata before invoking verify or download.
The result's verified field means size and SHA-256 matched the supplied
values, not that Waybill authenticated the metadata or checked platform
signatures. JSON-configurable deadlines are not part of the current machine command
surface.

## Structured portable archives

```sh
raco waybill --json build-archive ROOT DESTINATION FORMAT LAYOUT
```

Capability discovery lists the allowed FORMAT values (`zip`, `tar.gz`,
`tar.xz`, `tar.bz2`) and LAYOUT values (`directory`, `contents`),
and flags this command as mutating files, requiring native tools and
requiring trusted inputs. Provision the appropriate tar/zip executable
and compression support. Discovery does not probe tools or guarantee
that a particular host can produce each format.

The builder uses the existing archive staging and publication contract.
The destination must be outside the source directory. Unsupported
format/layout values are invalid requests (exit 2); filesystem and
native tool failures are operational failures (exit 4). Tool output is
not serialized or mixed with the protocol. The successful result is:

```json
{"schema_version":1,"ok":true,"result":{"command":"build-archive","built":true,"format":"tar.gz","layout":"contents"}}
```

The result means the native builder produced a nonempty archive and
published it; it does not attest to signatures, reproducibility,
archive safety for arbitrary untrusted inputs, or installation success.
It does not perform any post-publication hashing. In event mode
archive construction emits just the terminal result. The stdin request
transport accepts the same four positional arguments.

## Opt-in progress events

Capability discovery advertises `output_modes`: `json` and `json-events`.
Use the latter instead of `--json` to receive newline-delimited records:

```sh
raco waybill --json-events download HTTPS_URL FILE SIZE SHA256 MAX_BYTES
```

```json
{"schema_version":1,"event":"download-progress","bytes_received":0,"expected_bytes":3}
{"schema_version":1,"event":"download-progress","bytes_received":3,"expected_bytes":3}
{"schema_version":1,"event":"result","ok":true,"result":{"command":"download","verified":true,"size":3}}
```

Every record is flushed independently. Progress is emitted once at zero,
at intervals of at least the greater of 65536 bytes and one percent
of the expected size (rounded up), and at the final received byte count.
A zero-byte transfer may emit only one progress event. A failed transfer
can emit no progress or partial progress; even a complete byte count
does not imply digest verification or publication. Only the terminal
result and process exit status indicate success. All supported commands,
including the stdin request transport, work in either output mode.
Commands other than download emit only the terminal record. Error
records retain the same error envelope and exit codes.

Read stdout continuously, one line at a time. The event stream has one
writer on the invoking thread; a synchronous progress handoff prevents
an unbounded record queue and avoids a cancelled network worker
interrupting a JSON write. A blocked or broken output consumer may
delay or prevent completion; process interruption or a broken pipe
may omit the terminal record. No retries are implicit. Ordinary
`--json` remains a single result object with no event field.

## Process-level acceptance

The regression suite invokes the actual installed `raco waybill --json`
command in a subprocess, with separate file-backed stdin, stdout and
stderr. It checks discovery, a successful positional and stdin request,
all four documented exit statuses, single-object output framing and
unchanged artifact content. Library, CLI, regression test and package metadata changes trigger
exact-commit independent installation in the catalog consumer smoke
workflow.

## Structured native package construction

All existing native packaging commands accept the same positional arguments
after either `--json` or `--json-events`. The following tool names are
requirements, not runtime availability probes.

| Command | Positional arguments | Native tools |
| --- | --- | --- |
| build-deb | ROOT DESTINATION | dpkg-deb |
| build-rpm | ROOT SPEC DESTINATION | rpmbuild |
| build-appimage | APPDIR DESTINATION | appimagetool |
| build-flatpak | MANIFEST DESTINATION APP_ID BRANCH | flatpak-builder, flatpak |
| build-snap | ROOT DESTINATION | snap |
| build-pacman | RECIPE_DIRECTORY DESTINATION | makepkg |
| build-msi | WXS DESTINATION ARCH | wix (extensions preinstalled) |
| build-nsis | SCRIPT DESTINATION | makensis |
| build-msix | ROOT DESTINATION | MakeAppx |
| build-msix-bundle | PACKAGE_DIRECTORY DESTINATION | MakeAppx |
| build-dmg | APP DESTINATION VOLUME_NAME [sized] | ditto, hdiutil; du for sized |
| build-pkg | ROOT DESTINATION IDENTIFIER VERSION INSTALL_LOCATION | pkgbuild |

MSI architecture choices are x64, arm64 and x86. The MSI output must
not alias its WiX source; lexical and existing file-identity aliases
are rejected before staging or tool invocation. This check protects the
explicit source, not every file referenced by a caller-owned template.
Use stable, trusted source and output paths. DMG defaults to srcfolder
and accepts the optional positional literal sized. Discovery distinguishes
optional arguments from required ones; the tools array lists required base
tools and the optional_tools object describes conditional requirements.
No command executes during capability discovery.

A successful native build emits a terminal result, e.g.:

```json
{"schema_version":1,"ok":true,"result":{"command":"build-deb","built":true,"format":"deb"}}
```

MSI adds architecture and DMG adds strategy. The result reports successful
publication by the existing native builder, not signature, install or upgrade
qualification. No post-publication hashing is performed. Wrong arity or
invalid enumerated choices return exit 2; errors reported by the native
builder, including invalid build inputs, missing tools or filesystem
failures, return exit 4. Event mode emits only the terminal record.

Use trusted inputs, pre-provisioned toolchains and isolated build jobs.
Specs, PKGBUILD, NSIS scripts and other native build inputs can execute
code, modify state or access the network as permitted by the environment.
Machine mode does not add sandboxing, tool installation, native build
deadlines or guaranteed subprocess-tree termination. Native tool output
is suppressed rather than mixed into the JSON protocol. For diagnosis use
the existing human CLI in a controlled environment. Credentials, signing,
installer identity, package-manager behavior and publication remain with
the caller. No installer is executed by these commands.

## Read-only environment inspection

```sh
raco waybill --json doctor
```

Unlike static capabilities, doctor checks the current environment using
executable lookup. It reports `host` (Racket OS, runtime architecture,
Racket version), `probe: "executable-lookup"`, a `tools` object mapping
logical tool names to booleans, and a `builders` array. Each builder
has a command name and variants with required_tools, missing_tools and
status ("tools-found" or "missing-tools"). Archive variants distinguish
ZIP and each TAR format; DMG distinguishes srcfolder and sized. Other
builders use the default variant. The WiX and MakeAppx lookup aliases
match their library defaults. The report is a snapshot, not a guarantee
that the next invocation will use the same executable.

Missing tools are data, not an operational failure: successful inspection
returns exit 0 even if every native tool is missing. No subprocesses,
network requests, tool installation, or build actions are performed.
Raw executable paths and environment variable values are not returned.
Tool existence does not validate versions, extensions (such as WiX),
SDKs, compression support, permissions, executable trust, signing
credentials, platform compatibility or build inputs. The host architecture
is the Racket runtime architecture, which can differ from physical hardware.
Do not treat tools-found as build qualification. Use an appropriately
provisioned and isolated environment, and check the actual build result.

## Explicit-key envelope verification and detached signing

```sh
raco waybill --json verify-envelope ENVELOPE KEY_ID PUBLIC_KEY_FILE MAX_BYTES
raco waybill --json sign-gpg ARTIFACT DESTINATION KEY
raco waybill --json sign-gpg ARTIFACT DESTINATION KEY --homedir DIRECTORY
```

The public key file contains exactly 32 raw Ed25519 public key bytes, not
PEM or hexadecimal text. The caller explicitly trusts this key for the
supplied nonempty key ID. MAX_BYTES must be positive and at most 4194304,
covering the complete encoded envelope. No trust is inferred from metadata
or downloaded keys. The verifier authenticates the original payload bytes
before returning their size; it does not interpret or expose the payload.
Successful verification does not establish application identity, release
eligibility, freshness or artifact integrity. The result is:

```json
{"schema_version":1,"ok":true,"result":{"command":"verify-envelope","verified":true,"algorithm":"ed25519","payload_bytes":3}}
```

Malformed, oversized, untrusted or invalidly signed envelopes return exit 3
with code envelope-rejected. File-open/read failures and wrong-sized public
key files are operational failures (4); malformed CLI arguments return 2.
No envelope contents, key IDs, keys, file paths or raw errors are returned.

GPG signing uses the existing caller-provisioned keyring or GPG agent.
KEY is a nonempty key selector, not a secret. Optional homedir selects an
existing caller-controlled keyring environment. A nonexistent path or a
non-directory path fails before output staging or native invocation
(exit 4); Waybill does not create an explicit keyring directory.
This checks directory existence, not credential readiness. Neither CLI transport
accepts a passphrase or private-key bytes. The underlying builder uses an
empty tool stdin and suppresses native diagnostics. It publishes a detached
ASCII-armored signature only after successful native tool execution. Its
result reports command, signed:true and format:"openpgp-detached"; it is
not a recipient-side verification or trust decision. Do not retry signing
blindly. Caller controls key selection, provisioning, process isolation and
trust policy. GPG may access or modify its own keyring/agent state; no native
timeout or credential provisioning is implied. Both commands emit only a
terminal result in event mode. Windows Authenticode and macOS signing are also available in machine mode.

## Native certificate signing

```sh
raco waybill --json sign-authenticode SOURCE DESTINATION CERTIFICATE_SHA1 TIMESTAMP_URL
raco waybill --json sign-notarize-dmg SOURCE DESTINATION IDENTITY NOTARY_PROFILE
```

Authenticode selects an existing certificate-store identity using a
40-digit SHA-1 certificate thumbprint (not the artifact digest), and
uses SHA-256 file and timestamp digests through the existing SignTool
adapter. The timestamp service must be an HTTP(S) URL; use HTTPS when
available. DMG signing uses a nonempty, non-ad-hoc identity and a
preconfigured notary keychain profile. It delegates to codesign and xcrun,
including notarization, staple validation and final signature verification.
Both operate on staged copies and publish only after native steps succeed.
Use distinct source and destination paths to retain the unsigned original.
Both may access the network or credential-provider state; no private-key
bytes, passwords or automatic credential provisioning are accepted.

Success includes signed:true, native_verified:true, format and command;
DMG also includes notarized:true and stapled:true. These report successful
native workflow execution, not independent recipient trust or actual
product installation/upgrade qualification. Invalid arity, certificate
thumbprint, timestamp syntax or empty/ad-hoc identity/profile return 2.
Native, filesystem, credential or service failures return 4 with redacted
diagnostics. There is no implicit retry or native tool deadline.

Doctor additionally reports a separate signers array with command,
required_tools, missing_tools and status for GPG, Authenticode and DMG
signing. This is executable discovery only; it never enumerates keyrings,
certificate stores, identities, notary profiles, secrets or credentials.

## Unmanaged single-file transactions

```sh
raco waybill --json install-file SOURCE DESTINATION SIZE SHA256 quiescent absent
raco waybill --json install-file SOURCE DESTINATION SIZE SHA256 quiescent OLD_SIZE OLD_SHA256
raco waybill --json uninstall-file DESTINATION SIZE SHA256 quiescent
raco waybill --json update-status DESTINATION
```

Only caller-owned unmanaged regular files in a trusted parent directory
are supported. The literal quiescent is an explicit caller assertion:
the application is stopped and will remain stopped, and external
installers are coordinated. Waybill does not discover or stop processes.
Supply size and SHA-256 values from independently authenticated metadata.
The install command requires an absent destination for a fresh install,
or authenticates the existing file against OLD_SIZE and OLD_SHA256
before replacing it. It holds the shared lifecycle lock across prior
state validation and the nested transaction. Staged and installed file
checks verify the supplied new size and digest; these are integrity
checks, not runtime health checks. A mismatched digest or size returns
exit 3; an unexpected prior state, conflicting transaction or filesystem
failure returns 4. Wrong arity, invalid sizes/digests or missing literal
quiescent return 2. Uninstall validates the existing file before removal;
an absent destination returns outcome:"absent". It never runs a native
uninstaller. The persistent lock file remains after operations.

Install returns command, installed:true and size. Uninstall returns
command and outcome ("removed" or "absent"). A failed operation can
require inspection or recovery, including post-commit cleanup failure;
never infer that every failure rolled back. update-status returns a
pending_update object with kind and phase or null, plus booleans for
file_transaction_present, directory_transaction_present and
journal_temp_present. It performs no writes and is not a consistent
snapshot during concurrent activity. The status query cannot authorize
recovery or guarantee that the destination is safe to modify. A persistent
lock file by itself is not an unfinished transaction. No arbitrary
callback, shell command, automatic restart, native installation or
journal recovery is exposed. The transaction does not promise power-loss
durability.

### Explicit raw file recovery

```sh
raco waybill --json recover-file DESTINATION quiescent absent
raco waybill --json recover-file DESTINATION quiescent SIZE SHA256
```

Only use this command for a caller-owned unmanaged installation and
its trusted transaction markers, with the application confirmed stopped.
The expected state is the state *after recovery*, not necessarily the
current installed file. Under the shared lifecycle lock, Waybill predicts
the survivor from the raw transaction markers and validates its size
and digest before invoking the existing recovery primitive. For a pending
replacement or removal this may be the backup; for committed cleanup it
is the installed file. Explicit absence is permitted for a fresh rollback,
committed removal or already-absent clean state. Unexplained lone backups,
invalid marker contents, unexpected path kinds, directory transactions
and unfinished lifecycle journals are rejected before mutating the
transaction. After recovery, the final state is checked again.

The result contains outcome (clean, rolled-back or removed) and
survivor_verified (true only for a verified file). A mismatch before
recovery preserves the existing transaction files. A failure after
recovery may mean the transaction has already changed; inspect status
rather than assuming rollback. There is no automatic restart or
historical-version retention. A journaled update requires product-specific
quiescence and reconciliation using the existing library API; the raw
command never bypasses this requirement.

## Bounded plain directory integrity

```sh
raco waybill --json verify-directory ROOT SHA256 MAX_BYTES
```

The expected digest is a SHA-256 over the documented plain-tree-v1
canonical record, not the hash of an archive. See
[directory integrity](directory-integrity.md) for the encoding and scope.
A positive or zero MAX_BYTES bounds aggregate logical file size; a fixed
entry/depth/path limit bounds traversal records. The caller authenticates
the expected digest, owns the trusted tree, and prevents concurrent changes.
A successful response reports verified:true and profile:"plain-tree-v1".
Tree mismatch, unsupported entries or limit violations return exit 3 with
a stable tree-specific code; invalid CLI arguments return 2 and filesystem
failures return 4. No paths or record content are included in the response.
No directory installation or removal is performed. Links, special files,
and unsupported names are rejected; not all native application bundles
are representable. Ownership, ACLs, xattrs and other platform metadata are
outside this profile. Use platform-specific authentication as necessary.

## Authenticated plain directory transactions

```sh
raco waybill --json install-directory SOURCE DESTINATION SHA256 MAX_BYTES quiescent absent
raco waybill --json install-directory SOURCE DESTINATION SHA256 MAX_BYTES quiescent OLD_SHA256 OLD_MAX_BYTES
raco waybill --json uninstall-directory DESTINATION SHA256 MAX_BYTES quiescent
raco waybill --json recover-directory DESTINATION quiescent absent
raco waybill --json recover-directory DESTINATION quiescent SHA256 MAX_BYTES
```

All digests are independently authenticated plain-tree-v1 digests, not
archive hashes. Each maximum bounds the corresponding tree's aggregate
logical file size. The same trusted-parent, exclusive caller control,
quiescence and unmanaged-installation restrictions apply as for files.
Do not use for user data or native package-manager installations.
A fresh installation requires absence; replacement validates the entire
old tree under the lock. The prepared source must be a sibling directory
on the same filesystem. Its verified tree is moved, not copied: source
ownership transfers at the first rename, and a failed operation after
that point can consume the source. Reprepare and authenticate it before
retrying. Verify the installed tree before the transaction commits.
These are integrity checks, not executable runtime health checks.

Removal verifies the entire existing tree before authorizing recursive
removal, or returns absent if no directory exists. Raw recovery predicts
the survivor using the same marker rules as file recovery, checks the
expected tree (or absence) before mutation, and checks the final state.
Opposite-kind and journaled-lifecycle conflicts are rejected. Only use
trusted transaction markers and reserved directories; recovery may
remove discarded staging or backup trees. A lone unexplained backup
is never deleted. No automatic restart or retained historical version
is implied. A successful install reports installed:true and profile;
removal and recovery use the file-equivalent outcome fields. Tree
verification errors return 3, malformed requests 2, other operational
errors 4. A failure after commit is not necessarily a rollback.

The plain profile deliberately excludes links, special files and several
platform-specific attributes. It does not qualify arbitrary macOS bundles,
Windows ACLs or signing metadata. Platform-specific verification and
product lifecycle reconciliation remain the caller's responsibility.

## Optional runtime health probe before commit

Append this suffix to either install command after its complete prior-state arguments:

```text
--probe EXECUTABLE SIZE SHA256 TIMEOUT_SECONDS [ARG ...]
```

EXECUTABLE is an absolute path to a caller-provisioned trusted short-lived
diagnostic. Supply independently authenticated probe size/digest. The caller
also trusts its dependencies, arguments, environment and ancestor paths.
Use a stable executable outside transaction paths. Timeout is an integer
1–300 seconds; at most 64 arguments of up to 4096 characters without NUL.
Supply any target path explicitly as an argument; no arguments are added.
Working directory is the target's parent. Waybill adds no shell interpretation.

Under the installation lock, the probe is verified before installation
renames and again before execution. Candidate content is verified before
and after the probe, before commit. The direct-child helper closes stdin,
drains output and reaps the child before returning. Nonzero exit or timeout
returns exit 4, code health-probe-failed, and invokes rollback. Launch errors
are operational failures; integrity errors retain their codes. A cleanup
or rollback failure may require inspection and recovery. Success includes
health_probe_passed:true when a probe ran, or null otherwise.

This does not sandbox diagnostics, stop/restart applications, terminate
descendants, authenticate dynamic dependencies or guarantee an absolute
wall-clock deadline. The probe must not spawn children, detach, modify
installation/transaction paths or access untrusted inputs. Do not put
credentials in arguments. Directory ownership and profile limits are unchanged.

## Composed lifecycle acceptance fixture

The signed loopback TLS fixture in `waybill-test/explicit-tls-ca.rkt`
exercises library-owned bounded retrieval and caller-owned authentication
and release selection, then machine-mode verification, installation with
health probes, raw recovery and removal. It demonstrates that the CLI
consumes authenticated metadata rather than treating a successful
network transfer or envelope check as permission to install. The
fixture uses synthetic bytes and a test diagnostic, not a real product
installation. Application restart remains caller-owned.
