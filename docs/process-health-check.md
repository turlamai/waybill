# Process health probes

`waybill/install/process` provides `run-health-check!` for a short-lived,
caller-owned diagnostic executable. It returns true for exit code zero and
false for a nonzero exit or timeout. Invalid arguments and launch errors
raise exceptions. Supply an absolute executable path and a list of argument
strings; no shell is used, and Windows batch scripts are not supported.
The default timeout is 30 seconds. Standard input is closed and combined
output is drained without retaining it. The direct child is terminated and
reaped before returning on timeout or unwinding on interruption.

```racket
(require waybill/install/process waybill/install/transaction)
(install-file! source destination
  #:health-check
  (lambda (installed)
    (run-health-check! installed
                       #:arguments '("--self-test")
                       #:timeout-seconds 10)))
```

Use only an authenticated, short-lived diagnostic that does not spawn
descendants, detach, restart the application or modify installation
transaction paths. This helper owns only its direct child, not a process
tree or running application. The caller must stop the previous application
before installation and owns any post-commit restart and platform-specific
process supervision. The timeout bounds waiting for the direct child,
not OS process creation or termination latency. A failed probe triggers
rollback when used as the installation health-check callback.

The Agent install commands optionally accept a verified external probe with
--probe. See the [Agent CLI protocol](agent-cli.md#optional-runtime-health-probe-before-commit)
for bounded timeout and rollback semantics.
