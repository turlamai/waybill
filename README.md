# Waybill

**English** · [简体中文](README.zh-CN.md)

Waybill is a framework-neutral Racket library and CLI for packaging, signing and distributing software artifacts. Rivet and Glaze are its first integration targets.

## Status

The 0.1 source baseline includes nine native package builders, GPG, Windows Authenticode and macOS signing orchestration, Ed25519 release-envelope verification, update selection, bounded HTTPS artifact transfer and recoverable single-file installation. Rivet and Glaze integrations are in progress. Native tools must be installed separately; automated library tests do not imply certification of all installer or signing workflows.

See the [architecture](docs/architecture.md) for the first implementation scope and how the two frameworks will integrate.

## Install

Install from the catalog:

```sh
raco pkg install waybill
```

## Packaging and CLI

Native builders operate on caller-prepared payloads or manifests: DEB, RPM, AppImage, Flatpak, Snap, MSI, NSIS, DMG and component PKG. Frameworks retain runtime staging and application metadata; native package managers retain managed update ownership.

`raco waybill --help` lists verification, download and all nine native package construction commands. The corresponding library APIs live under `waybill/packaging/`.

## API

`download-artifact!` fetches an artifact over HTTPS; `receive-artifact!` consumes a caller-owned input port; `verify-artifact!` checks an existing file. Callers authenticate metadata (using `waybill/manifest/ed25519` where compatible) and supply the size, SHA-256 and optional signature validation callback. Returning `#f` or raising rejects the artifact. The destination is replaced only after validation. For private HTTPS endpoints, pass `#:trusted-ca-file` to the library or append `--ca-file PEM_FILE` to `raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES`. The explicit PEM roots replace the default trust roots for that download; certificate and hostname verification remain mandatory. The `waybill/install/transaction` module provides recoverable single-file replacement; application-directory replacement and restart remain caller responsibilities.

### Unmanaged single-file installation and removal

Use `waybill/install/transaction` for `install-file!`, `uninstall-file!` and `recover-file-install!`. Stop the application first and use a trusted parent directory. Removal returns `'removed` or `'absent`; recovery restores an uncommitted removal or completes committed cleanup. Native package managers own their uninstall operations. These transactions handle process interruption, not power-loss durability.

## Develop from source

Clone this repository and run these commands from its root:

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

CI checks artifact transfer on Linux, macOS, and Windows with Racket 9.0 and 9.3. See [Contributing](CONTRIBUTING.md) and the [security policy](SECURITY.md) for reporting paths.

## License

[MIT](LICENSE).
