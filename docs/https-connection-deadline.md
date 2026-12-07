# Connection and response header deadline

`download-artifact!` accepts optional `#:connect-timeout-seconds`, a finite
positive number of seconds or false (the default). The limit covers opening
the HTTPS connection (DNS, TCP and TLS) and obtaining response headers,
for each redirect hop separately. It does not replace body stall detection
or the outer total download deadline. Both transfer entry points require a
finite positive body stall timeout and a finite positive total timeout or
false. Invalid timeout arguments fail before staging or network access.
The body total deadline uses a monotonic clock. HTTPS certificate and hostname
verification are unchanged. A deadline error preserves the previous
destination and cleans staging through the existing download custodian.

Rivet adapters can pass their explicit connection deadline rather than
silently relying on a much longer total deadline. This is not a complete
replacement for its manifest or sibling asset fetch policy, and exact
caller-visible error and redirect parity still needs consumer tests.

The TLS regression fixture also exercises successful downloads with an
explicit connection deadline, relative HTTPS redirects, rejection of an
HTTPS-to-HTTP downgrade, and a server that completes TLS but never sends
response headers. It checks that failures preserve the previous artifact
and leave no staging directory. This fixture requires the existing OpenSSL
CLI used to create temporary test certificates.
