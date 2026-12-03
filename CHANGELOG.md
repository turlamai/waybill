# Changelog

## Unreleased

## 0.1 (proposed)

- Add native package builders for DEB, RPM, AppImage, Flatpak, Snap, MSI, NSIS, DMG and component PKG.
- Add GPG detached signing and macOS DMG signing/notarization orchestration.
- Add update channel and release/artifact eligibility selection.
- Add independent `raco waybill` commands for verification, bounded HTTPS download and DEB construction.
- Add shared Linux metadata and installer license helpers.
- Retain caller-owned runtime staging, trust policy and package-manager update ownership.
- Other package formats, signed feed integration and installation transactions remain separate workstreams.

- Initialize the Racket package layout, bilingual README, Scribble manual,
  and cross-platform CI.
- Record the planned shared update artifact boundary and integration scope.

- Add bounded artifact reception, SHA-256 verification, caller validation, HTTPS transport, and caller-owned staging cleanup.
- Publish the package to the Racket package catalog.
