# Plain directory integrity (plain-tree-v1)

The profile is intentionally restricted to ordinary quiescent directory
trees. It is a building block for authenticated installation, not a
general-purpose filesystem attestation or a signature format.

```racket
(require waybill/install/tree-integrity)
(directory-tree-sha256 root #:maximum-bytes 1048576)
(verify-directory-tree! root trusted-sha256 #:maximum-bytes 1048576)
```

The caller authenticates the expected SHA-256 independently, controls
the directory and its ancestors, and prevents concurrent changes.
The digest records the root, relative names, directories (including
empty directories), regular-file logical size, SHA-256 of file content,
and basic mode bits. File content is hashed incrementally via a port.
The root's basename is excluded, so moving the tree without changing
its contents or mode bits does not intentionally change the digest.

## Canonical bytes

The stream begins with ASCII `waybill-plain-tree-v1\n`. Each node is
visited in preorder, including the root with an empty relative name.
Within each directory, entries are sorted by ASCII component name in
ascending order. Paths join components with ASCII slash. The records
are ASCII, with decimal integers, a single space between fields,
and LF (not CRLF) endings:

```text
D MODE NAME_LENGTH:NAME\n
F MODE NAME_LENGTH:NAME SIZE SHA256\n
```

MODE is the numeric low nine permission bits (0–511), SIZE is logical
file size in bytes, and SHA256 is lowercase 64-digit hexadecimal. NAME
length is the number of ASCII bytes. There is no escaping or terminator
other than the stated record framing. The overall digest is SHA-256 of
these exact bytes. Windows mode bits are the runtime's stat representation
and may differ from POSIX; generate expected metadata for the intended
platform. File and directory modes are included; ownership is not.

Component names are restricted to ASCII letters, digits, dot, underscore,
space and hyphen, excluding trailing dot or space and common Windows
reserved device names. Case-insensitive sibling collisions are rejected.
Symbolic links (including directory links), special files, special
permission bits and regular files whose stat reports a hard-link count
other than one are rejected. Filesystem implementations may not report
all metadata reliably; this is not a malicious-filesystem sandbox.

## Bounds and limitations

MAX_BYTES bounds aggregate declared logical file size; zero is permitted.
A file hash reads at most its declared size, with a following EOF check.
Truncation or growth during that read is rejected. The profile accepts
at most 16384 entries including root, depth at most 32 and relative path
length at most 1024 bytes. Canonical records are accumulated in bounded
memory, but directory-list may allocate a larger OS-provided listing
before the entry cap is checked. No I/O timeout or concurrent-write
protection is provided. Root and ancestor trust is caller-owned.

Stable verification failure reasons are tree-unsupported-name,
tree-unsupported-entry, tree-limit, tree-changed and tree-digest-mismatch.
Underlying filesystem failures remain native errors. The verifier returns
the supplied root on success. It does not inspect or authenticate
ownership, ACLs, xattrs, resource forks, alternate data streams, signing
metadata, mount boundaries or application runtime behavior. It is not
sufficient to authenticate every macOS .app bundle or hostile tree.
No directory install/removal is performed by this API.
