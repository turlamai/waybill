# Unmanaged directory installation and removal

Use `waybill/install/directory` only for caller-owned application
directories outside native package-manager ownership. Keep mutable user data
outside the application tree. Stop all application processes first and
control the parent directory and its contents.

```racket
(require waybill/install/directory)
(uninstall-directory! destination #:check owns-installation?)
```

The required predicate receives the normalized installation path, must
return exactly `#t` to authorize recursive removal, and must not modify
the installation. The API returns `'removed` or `'absent`.
An existing unfinished operation must be recovered first using
`recover-directory-install!`. Installation and removal share the same
advisory lock. Filesystem roots and symlink transaction paths are rejected.
Do not mix file and directory transaction APIs for unfinished destinations.

| Interruption point | Recovery |
| --- | --- |
| Before removal intent is published | Retain the installed tree |
| After intent, before or after renaming the tree | Roll back to the original installation |
| After commit, during recursive backup cleanup | Finish removing the backup |
| Conflicting or unexplained state | Fail without deleting the sole surviving installation |

This is a process-interruption protocol, not a power-loss durability
guarantee. The persistent lock file must not be removed by cooperating
installers. Do not use for native package manager uninstall, arbitrary
directories or user-data cleanup.

For a restricted plain directory tree, see [directory integrity](directory-integrity.md).
This profile is a building block for authenticated directory transactions,
not an authorization to uninstall arbitrary directories or validate all
native application bundles.

The machine CLI additionally supports authenticated plain-tree-v1 install,
uninstall and raw recovery with explicit quiescence. See [Agent CLI
protocol](agent-cli.md#authenticated-plain-directory-transactions).
The profile is deliberately narrower than the general library callback
contract; it does not cover all native application bundles.
