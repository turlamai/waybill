# Update lifecycle orchestration

The `waybill/install/update` module coordinates unmanaged file and
directory updates through `apply-file-update!` and
`apply-directory-update!`. Both take a prepared source, destination,
and four required single-path callbacks:

- `#:stop`: stop the previous application and confirm it is no longer
  running or holding installation files.
- `#:check`: validate the prepared payload before placement, using the
  existing install transaction's validation contract.
- `#:health-check`: verify the installed version before commit; do not
  leave a process running or holding files if validation fails.
- `#:restart`: launch the installed application only after the
  installation returns successfully.

Each callback must return exactly true to approve its phase. The caller
must authenticate release metadata and payloads, own a trusted parent
directory, and coordinate external installers. The shared persistent
installation lock now covers the entire lifecycle, including shutdown and
restart. Competing Waybill operations fail rather than wait. Callbacks must not mutate transaction
paths or reenter the updater.

```racket
(require waybill/install/update)
(apply-file-update! prepared destination
  #:stop stop-application!
  #:check verify-payload!
  #:health-check verify-installed!
  #:restart start-application!)
```

A normal return gives the destination. Ordinary failures raise
`exn:fail:update` with phase `'stop`, `'install` or `'restart`
and the underlying exception in `exn:fail:update-cause` when available.
Breaks are propagated, not converted to success.

An installation error does not prove rollback completed: it may be a
recovery failure or an error during postcommit cleanup. The updater does
not automatically restart on installation failure. Recover the relevant
installation transaction, verify the surviving version, then decide
whether and how to restart it. A restart failure after a successful
installation does not roll back the committed version. Retrying restart
does not require repeating installation.

This is synchronous lifecycle orchestration, not a persistent supervisor,
native installer, process discovery mechanism, or power-loss-safe
workflow journal. User interfaces, privileged operations, and restart
policy remain at the caller boundary.
