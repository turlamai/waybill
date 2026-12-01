# Architecture

Waybill will let Rivet and Glaze share the code that turns a selected update
artifact into a verified local file. Both frameworks keep their own public
interfaces and depend on Waybill independently.

| Owner | Responsibility |
| --- | --- |
| Keel | Framework-neutral manifest and artifact data models. |
| Rivet and Glaze | Authenticate the exact bytes of each existing signed feed and select an eligible artifact. Supply product trust and artifact validation policy. |
| Waybill | Download over HTTPS with transfer limits and deadlines. Report progress, honor cancellation, verify length and digest, and run any caller-supplied artifact validation before final placement. Clean up temporary files on failure. |
| Products and platform adapters | Generate and sign installers, apply updates, restart the app and recover from unsuccessful upgrades. |

## First implementation

Use the current Rivet download path as the reference. Compare it against
Glaze's path and preserve each caller's observable behavior, especially
Glaze's artifact-signature policy. Design the shared entry point around a
selected artifact so legacy signed-feed formats and key configuration stay
at the caller boundary.

Validate size and digest mismatches, cancellation, stalled transfers, and
cleanup with deterministic tests. Add integration fixtures for each
framework's existing feed and artifact rules before adopting the package in
either framework. Signed upgrade, restart and recovery evidence belongs to
the product rollout.

The [December 1 distribution decision](https://github.com/turlamai/rivet/issues/506#issuecomment-7303892918)
records the earlier ownership baseline. The planned extraction changes
where transfer and file validation live. The existing feed and installation
boundaries described there still apply.
