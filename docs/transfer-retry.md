# Bounded transfer retry

The `waybill` module exports `retryable-transfer-failure?` and
`call-with-transfer-retry`. Ordinary transfer calls still make one
attempt; retry is an explicit consumer policy.

```racket
(require waybill)
(define stop (make-semaphore 0))
(define cancel (semaphore-peek-evt stop))
(define raw
  (call-with-transfer-retry
   (lambda ()
     (fetch-https-bytes "https://example.com/manifest.json"
                        #:maximum-bytes 1048576
                        #:connect-timeout-seconds 5
                        #:stall-timeout-seconds 5
                        #:total-timeout-seconds 10
                        #:cancel-evt cancel))
   #:maximum-attempts 3
   #:initial-delay-seconds 0.25
   #:maximum-delay-seconds 2
   #:cancel-evt cancel))
;; Authenticate the original signed metadata outside this retry boundary.
```

The attempt count includes the initial call and must be an exact positive
integer. Both delay values must be finite nonnegative numbers, and the
initial delay must not exceed the cap. Defaults are three attempts,
0.25 seconds initial delay and two seconds maximum delay. Backoff doubles
after each failure up to the cap; no jitter is applied. The optional
`#:on-retry` callback receives the failed attempt number (one-based),
the original structured exception and the delay before the next attempt.
It runs only when another attempt is permitted, outside the protected
attempt; its own failures propagate unchanged.

Only deliberate connection, stall and total timeouts and HTTP statuses
408, 502, 504 qualify by default. The predicate returns a boolean for any
value. Cancellation, byte-limit, integrity, trust and URL policy failures,
unknown reasons, native TLS/network/filesystem failures and other HTTP
statuses propagate unchanged. In particular 429 and 503 may require
Retry-After handling, which is not supported here. The final retryable
exception is re-raised unchanged if the attempt budget is exhausted.

Use a persistent cancellation event as described in
[transfer cancellation](transfer-cancellation.md). Cancellation prevents
new attempts and interrupts backoff; forward the same event to each
transfer to cancel active network I/O. A completed successful transfer
is not retroactively cancelled. Thread breaks propagate.

Each thunk invocation must perform a fresh, bounded, repeatable transfer.
Do not reuse a partially consumed input port or wrap installation, signing,
metadata verification, or other non-repeatable operations. Callbacks must
be safe to repeat. The wrapper bounds the number of attempts and scheduled
delays, not the runtime of arbitrary thunks or callbacks. Set per-attempt
transfer deadlines and enforce any tighter end-to-end product budget in
the caller. It does not implement resumable downloads or Retry-After.
