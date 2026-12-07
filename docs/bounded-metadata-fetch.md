# Bounded HTTPS metadata fetch

Use `fetch-https-bytes` from `waybill` for small release metadata,
where an authenticated size and SHA-256 may not yet exist.

```racket
(require waybill waybill/manifest/ed25519)
(define raw
  (fetch-https-bytes "https://example.com/releases/manifest.json"
                     #:maximum-bytes (* 1024 1024)
                     #:connect-timeout-seconds 5
                     #:stall-timeout-seconds 5
                     #:total-timeout-seconds 20))
;; resolve-trusted-key and parse-payload belong to the consumer.
(verify-ed25519-envelope (open-input-bytes raw)
                         resolve-trusted-key parse-payload)
```

The byte limit is required and must be a positive exact integer. The
operation returns immutable response bytes after HTTP 200 and EOF, or
raises on errors. It never creates a destination file. The body limit
bounds bytes accumulated by Waybill, not all memory used by the HTTP/TLS
implementation. Use the file-based authenticated artifact download API
for large binaries. A declared Content-Length must be unambiguous,
valid, within the cap and equal to the actual body byte count.
Unsolicited content encodings, simultaneous Content-Length and
Transfer-Encoding, and transfer codings other than a single chunked
coding are rejected. Close-delimited and chunked responses have no
independent expected length; framing/decoding remains delegated to
Racket's HTTP implementation. Transparent content decoding is disabled
for Waybill HTTPS requests. Authenticate the original bytes separately.

All three deadlines are finite positive seconds: connection and response
headers per redirect hop (default 10), body stall (default 10), and
overall network worker (default 30). The overall deadline includes
redirects and transfer; it does not include loading explicit CA roots.
Breaking the waiting thread or exceeding a deadline shuts down the
network custodian. HTTP downgrades, userinfo and more than ten redirects
are rejected. Explicit CA roots are scoped to the fetch; hostname and
certificate verification are never disabled.

The bytes are **not signed or digest-verified by the fetch**. Authenticate
the original bytes using the consumer's existing trust policy before
parsing the payload or making an update decision. This API does not
replace Rivet's sibling-asset URL resolution or legacy feed readers;
integrate those contracts independently. It does not change product
rollout policy or claim compatibility with previously deployed readers.
