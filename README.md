# Waybill

**English** · [简体中文](README.zh-CN.md)

Waybill is a framework-neutral Racket library and CLI for packaging, signing and distributing software artifacts. Rivet and Glaze are its first integration targets.

## Status

The proposed 0.1 baseline includes nine native package builders, GPG and macOS signing orchestration, update selection and bounded HTTPS artifact transfer. Rivet and Glaze integrations are in progress. Native tools must be installed separately; automated library tests do not imply certification of all installer or signing workflows.

See the [architecture](docs/architecture.md) for the first implementation scope and how the two frameworks will integrate.

## Install

Install from the catalog:

```sh
raco pkg install waybill
```

## Packaging and CLI

Native builders operate on caller-prepared payloads or manifests: DEB, RPM, AppImage, Flatpak, Snap, MSI, NSIS, DMG and component PKG. Frameworks retain runtime staging and application metadata; native package managers retain managed update ownership.

`raco waybill --help` lists the standalone verification, download and DEB commands. Other builders are available as library APIs under `waybill/packaging/`.

## API

`download-artifact!` fetches an artifact over HTTPS; `receive-artifact!` consumes a caller-owned input port; `verify-artifact!` checks an existing file. Callers authenticate metadata and supply the size, SHA-256 and optional signature validation callback. Returning `#f` or raising rejects the artifact. The destination is replaced only after validation. Installation, restart and recovery remain outside Waybill.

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
