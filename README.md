# Waybill

**English** · [简体中文](README.zh-CN.md)

Waybill is a Racket package scaffold for downloading and validating software update artifacts. Rivet and Glaze are its intended first consumers.

## Status

The package and manual build from source. The update artifact API and implementation are pending, and the package is unpublished.

See the [architecture](docs/architecture.md) for the first implementation scope and how the two frameworks will integrate.

## Develop from source

Clone this repository and run these commands from its root:

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

The smoke test loads the empty `waybill` collection. CI checks the scaffold on Linux, macOS, and Windows with Racket 9.0 and 9.3. See [Contributing](CONTRIBUTING.md) and the [security policy](SECURITY.md) for reporting paths.

## License

[MIT](LICENSE).
