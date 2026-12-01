# Waybill maintainer contract

## Scope

Waybill is a framework-neutral Racket library for fetching and validating
update artifacts. Read [docs/architecture.md](docs/architecture.md) for
the first implementation scope. Use `{skills_root}/tlai-product/SKILL.md`
for family workflow guidance and the [repository layout standard](https://github.com/turlamai/turlamai.github.io/blob/master/docs/REPOSITORY-LAYOUT-STANDARD.md)
for package structure.

Keep Rivet and Glaze out of the library's dependency graph. Feed parsing,
original-byte signature verification and trust configuration belong to
the calling framework or product. Preserve any artifact-signature policy
through the caller's validation step before final file placement. Products
and platform adapters own installer creation, installation, restart and
recovery.

## Validation and handoff

- Use `waybill/` for the library, `waybill-doc/` for Scribble and
  `waybill-test/` for tests. Prefix test modules with `waybill-`.
- Run `raco test -p waybill` and
  `raco setup --doc-index --check-pkg-deps --pkgs waybill` from a linked
  install. Keep the Linux, macOS and Windows CI matrix green.
- Update Scribble, paired English and Chinese READMEs, and the changelog
  when behavior or public usage changes.
- Record cross-repository implementation and validation in issues. Link
  [Rivet #506](https://github.com/turlamai/rivet/issues/506) when changing
  the recorded ownership boundary. Keep package publication separate
  from source integration and downstream release qualification.
