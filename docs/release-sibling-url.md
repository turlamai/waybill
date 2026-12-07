# Release sibling URLs

`waybill/release-url` exports a pure URL construction helper for release
sidecars and sibling artifacts. It is separate from the network transfer API.

```racket
(require waybill/release-url)
(release-sibling-url
 "https://example.com/releases/v1.2.3/manifest.json"
 "app-linux-x64.tar.gz.sha256")
;; "https://example.com/releases/v1.2.3/app-linux-x64.tar.gz.sha256"
```

Supply a caller-approved absolute HTTPS release file URL with a host and
no userinfo. The parsed port and directory are retained. The final path
segment is replaced with a single filename made of ASCII unreserved
characters (letters, digits, hyphen, underscore, period and tilde).
Empty, dot and dot-dot segments, decoded reserved characters and path
parameters are rejected, including in the base path. The query and
fragment are always discarded; credentials or parameters from the feed URL
are not copied to sibling URLs. Invalid base URL diagnostics omit the input
URL to avoid leaking credentials.

This deliberately narrow helper reserializes the parsed URL, so it is
not suitable for opaque or presigned URLs, unusual path encodings or
servers requiring inherited query parameters. In those cases use an
explicit caller-approved asset URL. This is URL construction, not a
network origin allowlist: DNS resolution and subsequent redirects belong
to the transport policy. It does not establish artifact authenticity.
Verify metadata and artifact integrity under the caller's existing trust
policy before installing or executing anything.

Consumer adapters must qualify their existing release URL conventions
before using this helper. No changes to Rivet or Glaze are implied.
