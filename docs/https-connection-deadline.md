# Connection and response header deadline

`download-artifact!` accepts optional `#:connect-timeout-seconds`, a finite
positive number of seconds or false (the default). The limit covers opening
the HTTPS connection (DNS, TCP and TLS) and obtaining response headers,
for each redirect hop separately. It does not replace body stall detection
or the outer total download deadline. HTTPS certificate and hostname
verification are unchanged. A deadline error preserves the previous
destination and cleans staging through the existing download custodian.

Rivet adapters can pass their explicit connection deadline rather than
silently relying on a much longer total deadline. This is not a complete
replacement for its manifest or sibling asset fetch policy, and exact
caller-visible error and redirect parity still needs consumer tests.
