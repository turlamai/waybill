# Changelog

## Unreleased

- Add recoverable single-file uninstallation with explicit commit state and shared installation locking.
- Expose per-download explicit HTTPS CA trust in the CLI with mandatory hostname verification and TLS regression tests.

## 0.1

- Add native package builders for DEB, RPM, AppImage, Flatpak, Snap, MSI, NSIS, DMG and component PKG.
- Add GPG detached signing, Windows Authenticode signing and macOS DMG signing/notarization orchestration.
- Add update channel and release/artifact eligibility selection.
- Add independent `raco waybill` commands for verification, bounded HTTPS download and all nine native package construction targets.
- Add shared Linux metadata and installer license helpers.
- Retain caller-owned runtime staging, trust policy and package-manager update ownership.
- Add Ed25519 release-manifest envelope verification and recoverable single-file installation transactions.
- Application-directory transactions, additional package formats and framework protocol integration remain separate workstreams.

- Initialize the Racket package layout, bilingual README, Scribble manual,
  and cross-platform CI.
- Record the planned shared update artifact boundary and integration scope.

- Add bounded artifact reception, SHA-256 verification, caller validation, HTTPS transport, and caller-owned staging cleanup.
- Publish the package to the Racket package catalog.
