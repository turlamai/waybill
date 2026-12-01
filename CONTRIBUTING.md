# Contributing

Start with the [architecture](docs/architecture.md). Keep pull requests small
and describe any caller behavior or compatibility they affect.

1. Install the package from source using the [README](README.md).
2. Run `raco test -p waybill`.
3. Run `raco setup --doc-index --check-pkg-deps --pkgs waybill`.
4. Update the Scribble manual, tests and changelog for behavioral changes.
   Keep the English and Chinese READMEs in sync for user-facing changes.

Use GitHub issues for ordinary defects and proposals. Report suspected
vulnerabilities through the [security policy](SECURITY.md).
