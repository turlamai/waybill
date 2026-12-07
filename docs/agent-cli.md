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

Discover supported operations before invoking them. Only the three commands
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
structured transfer failures and 4 for other operational failures. Transfer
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
signatures. Native packaging and lifecycle commands and JSON-configurable deadlines
are not part of the current machine command surface.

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
unchanged artifact content. CLI changes also trigger exact-commit
independent installation in the catalog consumer smoke workflow.
