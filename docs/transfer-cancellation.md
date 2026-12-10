# Transfer cancellation

The four public transfer entry points (`receive-artifact!`,
`download-artifact!`, `fetch-https-bytes` and `fetch-https-file!`) and
the opt-in `call-with-transfer-retry` wrapper accept optional
`#:cancel-evt`. The default `#f` preserves previous behavior. Supply a
non-consuming event that remains ready after cancellation, not a channel
carrying a single message or a consuming semaphore event. Readiness is
the signal; zero, one or multiple synchronization results are ignored.

```racket
(require waybill)
(define stop (make-semaphore 0))
;; Run the operation in a worker. Another thread can request cancellation
;; by calling (semaphore-post stop).
(fetch-https-bytes "https://example.com/manifest.json"
                   #:maximum-bytes 1048576
                   #:cancel-evt (semaphore-peek-evt stop))
```

A cancellation observed before publication raises an
`exn:fail:waybill:transfer?` exception with reason `cancelled`.
An already-ready event prevents staging or network access.
Network cancellation shuts down the operation's worker custodian,
including connections; the worker cannot publish the destination.
The caller observes cancellation again before publishing a download.

Direct reception observes cancellation during input waits and before and
after verification. It does not close the caller-owned input port or
forcibly terminate the caller thread. A blocking custom input port,
filesystem operation or arbitrary progress/validation callback can delay
direct cancellation. HTTPS operations can interrupt their worker-owned
callbacks; callbacks must tolerate interruption and avoid external side
effects. TLS context initialization and final cleanup are not preempted
by the cancellation event.

A cancellation request racing final publication is not a rollback:
after the last cancellation check, a rename may commit, and a completed
fetch may return bytes. Treat success as completion. If cancellation
is reported, the previously installed destination is not replaced.
This API adds no retry behavior.
