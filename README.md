# Waybill

**English** · [简体中文](README.zh-CN.md)

Waybill is a Racket library for downloading and validating software update artifacts. Rivet and Glaze are its intended first consumers.

## Status

The initial API is under development and validation. The package is published in the [Racket package catalog](https://pkgs.racket-lang.org/), and neither framework has migrated yet.

See the [architecture](docs/architecture.md) for the first implementation scope and how the two frameworks will integrate.

## Install

Install from the catalog:

```sh
raco pkg install waybill
```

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
