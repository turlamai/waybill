# Structured transfer failures

Waybill's public transfer API reports its own deliberate operational
failures as an `exn:fail` subtype. Existing exception handlers and
diagnostic messages remain compatible. Use the predicate and accessors
exported from `waybill` instead of parsing message strings.

| Reason symbol | Meaning |
| --- | --- |
| `cancelled` | Caller cancellation observed before publication |
| `connect-timeout` | Per-hop connection or response headers exceeded the deadline |
| `stall-timeout` | No body progress within the configured idle interval |
| `total-timeout` | Body or outer network deadline exceeded |
| `byte-limit` | Response exceeds permitted body size |
| `invalid-size-limit` | Invalid authenticated size or configured limit |
| `size-mismatch` | Actual size differs from authenticated size |
| `digest-mismatch` | SHA-256 differs from authenticated digest |
| `validation-rejected` | Caller validation returned false |
| `url-policy` | Initial or redirected URL violates HTTPS policy |
| `redirect-limit` | Redirect budget exhausted |
| `redirect-location` | Redirect lacks Location |
| `http-status` | Unexpected HTTP response status |
| `invalid-http-status` | HTTP status not recognized by Waybill |
| `response-framing` | Unsupported or ambiguous response framing in metadata or file retrieval |
| `response-length-mismatch` | Streamed byte count differs from Content-Length |

`exn:fail:waybill:transfer-operation` identifies the operation that
raised the exception, which can be a nested receive or verify operation.
`exn:fail:waybill:transfer-http-status` contains the status code when
available for the HTTP status and redirect reasons, otherwise false.
`exn:fail:waybill:transfer-reason` is a symbol; consumers should handle
unknown future reasons conservatively.

```racket
(require waybill)
(with-handlers ([exn:fail:waybill:transfer?
                 (lambda (e)
                   (hasheq 'operation (exn:fail:waybill:transfer-operation e)
                           'reason (exn:fail:waybill:transfer-reason e)
                           'http-status (exn:fail:waybill:transfer-http-status e)))])
  (fetch-https-bytes "https://example.com/manifest.json"
                     #:maximum-bytes (* 1024 1024)))
```

Argument contract failures, thread breaks, native networking/TLS and
filesystem exceptions, and exceptions raised by caller callbacks keep
their existing exception types. In particular, Waybill does not guess
whether a native TLS failure is transient. The new reason values do not
authorize automatic retries: trust, integrity and policy failures must
not be retried as transient network errors, and even retryable-looking
timeouts require a caller-owned bounded retry and cancellation policy.

HTTP failure exceptions additionally expose `exn:fail:waybill:transfer-retry-after` (nonnegative exact seconds, `#f` for absent, or `invalid` for unusable values). For explicit opt-in retries, see [bounded transfer retry](transfer-retry.md).
