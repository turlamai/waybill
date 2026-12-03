#lang racket/base
(require racket/match
         waybill
         waybill/packaging/deb
         waybill/packaging/rpm
         waybill/packaging/appimage
         waybill/packaging/flatpak
         waybill/packaging/snap
         waybill/packaging/msi
         waybill/packaging/nsis
         waybill/packaging/dmg
         waybill/packaging/pkg)
(provide run-cli)

(define (size-value value)
  (define n (and (regexp-match? #px"^[0-9]+$" value) (string->number value)))
  (unless (exact-nonnegative-integer? n)
    (error 'waybill "size must be a nonnegative integer"))
  n)

(define (run-cli args)
  (match (vector->list args)
    [(list "verify" path size digest)
     (verify-artifact! path (size-value size) digest)
     (displayln "Artifact verified.")]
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
    [(list "build-dmg" app destination volume-name)
     (build-dmg! app destination #:volume-name volume-name)
     (displayln "DMG image built.")]
    [(list "build-pkg" root destination identifier version location)
     (build-pkg! root destination #:identifier identifier #:version version
                 #:install-location location)
     (displayln "Component PKG built.")]
    [(list (or "--help" "-h" "help"))
     (displayln "Usage: raco waybill verify FILE SIZE SHA256")
     (displayln "       raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES")
     (displayln "       raco waybill build-deb ROOT DESTINATION")
     (displayln "       raco waybill build-rpm ROOT SPEC DESTINATION")
     (displayln "       raco waybill build-appimage APPDIR DESTINATION")
     (displayln "       raco waybill build-flatpak MANIFEST DESTINATION APP_ID BRANCH")
     (displayln "       raco waybill build-snap ROOT DESTINATION")
     (displayln "       raco waybill build-msi WXS DESTINATION ARCH")
     (displayln "       raco waybill build-nsis SCRIPT DESTINATION")
     (displayln "       raco waybill build-dmg APP DESTINATION VOLUME_NAME")
     (displayln "       raco waybill build-pkg ROOT DESTINATION IDENTIFIER VERSION INSTALL_LOCATION")
     (displayln "Supply size and digest from independently authenticated metadata.")
     (displayln "Native toolchains and trusted build inputs must be provisioned separately.")
     (displayln "NSIS scripts must use the WAYBILL_OUTPUT macro; MSI extensions must be preinstalled.")]
    [_ (error 'waybill "invalid arguments; use raco waybill --help")]))

