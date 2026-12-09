#lang racket/base
(require racket/match
         "json-commands.rkt"
         waybill
         waybill/packaging/deb
         waybill/packaging/rpm
         waybill/packaging/appimage
         waybill/packaging/flatpak
         waybill/packaging/snap
         waybill/packaging/msi
         waybill/packaging/nsis
         waybill/packaging/dmg
         waybill/packaging/pkg
         waybill/packaging/archive
         waybill/packaging/msix
         waybill/packaging/pacman)
(provide run-cli)

(define (size-value value)
  (define n (and (regexp-match? #px"^[0-9]+$" value) (string->number value)))
  (unless (exact-nonnegative-integer? n)
    (error 'waybill "size must be a nonnegative integer"))
  n)

(define (run-cli args)
  (match (vector->list args)
    [(list "--json" rest ...)
     (run-json-cli rest)]
    [(list "--json-events" rest ...)
     (run-json-cli rest #:events? #t)]
    [(list "verify" path size digest)
     (verify-artifact! path (size-value size) digest)
     (displayln "Artifact verified.")]
    [(list "download" url path size digest maximum
           "--ca-file" ca-file)
     (download-artifact! url path #:size (size-value size)
                         #:sha256 digest #:maximum-bytes (size-value maximum)
                         #:trusted-ca-file ca-file)
     (displayln "Artifact downloaded and verified.")]
    [(list "download" url path size digest maximum)
     (download-artifact! url path #:size (size-value size)
                         #:sha256 digest #:maximum-bytes (size-value maximum))
     (displayln "Artifact downloaded and verified.")]
    [(list "build-deb" root destination)
     (build-deb! root destination)
     (displayln "Debian package built.")]
    [(list "build-rpm" root spec destination)
     (build-rpm! root spec destination)
     (displayln "RPM package built.")]
    [(list "build-appimage" root destination)
     (build-appimage! root destination)
     (displayln "AppImage built.")]
    [(list "build-flatpak" manifest destination app-id branch)
     (build-flatpak! manifest destination #:app-id app-id #:branch branch)
     (displayln "Flatpak bundle built.")]
    [(list "build-snap" root destination)
     (build-snap! root destination)
     (displayln "Snap package built.")]
    [(list "build-msi" source destination architecture)
     (build-msi! source destination #:architecture architecture)
     (displayln "MSI installer built.")]
    [(list "build-nsis" script destination)
     (build-nsis! script destination)
     (displayln "NSIS installer built.")]
    [(list "build-pacman" recipe destination)
     (build-pacman! recipe destination)
     (displayln "Unsigned Pacman package built.")]
    [(list "build-msix" root destination)
     (build-msix! root destination)
     (displayln "Unsigned MSIX package built.")]
    [(list "build-msix-bundle" root destination)
     (build-msix-bundle! root destination)
     (displayln "Unsigned MSIX bundle built.")]
    [(list "build-archive" root destination format layout)
     (unless (member format '("zip" "tar.gz" "tar.xz" "tar.bz2"))
       (error 'waybill "unsupported archive format"))
     (unless (member layout '("directory" "contents"))
       (error 'waybill "unsupported archive layout"))
     (build-archive! root destination
                     #:format (string->symbol format)
                     #:layout (string->symbol layout))
     (displayln "Archive built.")]
    [(list "build-dmg" app destination volume-name "sized")
     (build-dmg! app destination #:volume-name volume-name #:strategy 'sized)
     (displayln "DMG image built.")]
    [(list "build-dmg" app destination volume-name)
     (build-dmg! app destination #:volume-name volume-name)
     (displayln "DMG image built.")]
    [(list "build-pkg" root destination identifier version location)
     (build-pkg! root destination #:identifier identifier #:version version
                 #:install-location location)
     (displayln "Component PKG built.")]
    [(list (or "--help" "-h" "help"))
     (displayln "Usage: raco waybill verify FILE SIZE SHA256")
     (displayln "       raco waybill --json capabilities | verify FILE SIZE SHA256 | download HTTPS_URL FILE SIZE SHA256 MAX_BYTES [--ca-file PEM_FILE] | request")
     (displayln "       raco waybill --json build-archive ROOT DESTINATION FORMAT LAYOUT")
     (displayln "       raco waybill --json build-<native-format> ARGS... (same positional arguments; discover with capabilities)")
     (displayln "       raco waybill --json doctor  (read-only executable discovery)")
     (displayln "       raco waybill --json verify-envelope ENVELOPE KEY_ID PUBLIC_KEY_FILE MAX_BYTES")
     (displayln "       raco waybill --json sign-gpg ARTIFACT DESTINATION KEY [--homedir DIRECTORY]")
     (displayln "       raco waybill --json sign-authenticode SOURCE DESTINATION CERTIFICATE_SHA1 TIMESTAMP_URL")
     (displayln "       raco waybill --json sign-notarize-dmg SOURCE DESTINATION IDENTITY NOTARY_PROFILE")
     (displayln "       raco waybill --json install-file SOURCE DESTINATION SIZE SHA256 quiescent absent")
     (displayln "       raco waybill --json install-file SOURCE DESTINATION SIZE SHA256 quiescent OLD_SIZE OLD_SHA256")
     (displayln "       raco waybill --json uninstall-file DESTINATION SIZE SHA256 quiescent")
     (displayln "       raco waybill --json update-status DESTINATION")
     (displayln "       raco waybill --json recover-file DESTINATION quiescent absent")
     (displayln "       raco waybill --json recover-file DESTINATION quiescent SIZE SHA256")
     (displayln "       raco waybill --json verify-directory ROOT SHA256 MAX_BYTES")
     (displayln "       raco waybill --json install-directory SOURCE DESTINATION SHA256 MAX_BYTES quiescent absent")
     (displayln "       raco waybill --json install-directory SOURCE DESTINATION SHA256 MAX_BYTES quiescent OLD_SHA256 OLD_MAX_BYTES")
     (displayln "       raco waybill --json uninstall-directory DESTINATION SHA256 MAX_BYTES quiescent")
     (displayln "       raco waybill --json recover-directory DESTINATION quiescent absent")
     (displayln "       raco waybill --json recover-directory DESTINATION quiescent SHA256 MAX_BYTES")
     (displayln "       Append --probe EXECUTABLE SIZE SHA256 TIMEOUT_SECONDS [ARG ...] to either install command")
     (displayln "       raco waybill --json-events COMMAND [ARGS...]  (newline-delimited progress and result)")
     (displayln "       raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES [--ca-file PEM_FILE]")
     (displayln "       raco waybill build-deb ROOT DESTINATION")
     (displayln "       raco waybill build-rpm ROOT SPEC DESTINATION")
     (displayln "       raco waybill build-appimage APPDIR DESTINATION")
     (displayln "       raco waybill build-flatpak MANIFEST DESTINATION APP_ID BRANCH")
     (displayln "       raco waybill build-snap ROOT DESTINATION")
     (displayln "       raco waybill build-msi WXS DESTINATION ARCH")
     (displayln "       raco waybill build-nsis SCRIPT DESTINATION")
     (displayln "       raco waybill build-dmg APP DESTINATION VOLUME_NAME [sized]")
     (displayln "       raco waybill build-pacman RECIPE_DIRECTORY DESTINATION")
     (displayln "       raco waybill build-msix ROOT DESTINATION")
     (displayln "       raco waybill build-msix-bundle PACKAGE_DIRECTORY DESTINATION")
     (displayln "       raco waybill build-archive ROOT DESTINATION FORMAT LAYOUT")
     (displayln "Archive formats: zip, tar.gz, tar.xz, tar.bz2; layouts: directory, contents.")
     (displayln "       raco waybill build-pkg ROOT DESTINATION IDENTIFIER VERSION INSTALL_LOCATION")
     (displayln "An explicit CA PEM file replaces default roots for this download; hostname verification remains required.")
     (displayln "Supply size and digest from independently authenticated metadata.")
     (displayln "Native toolchains and trusted build inputs must be provisioned separately.")
     (displayln "NSIS scripts must use the WAYBILL_OUTPUT macro; MSI extensions must be preinstalled.")]
    [_ (error 'waybill "invalid arguments; use raco waybill --help")]))

