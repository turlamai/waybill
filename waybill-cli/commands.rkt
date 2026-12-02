#lang racket/base
(require racket/match waybill waybill/packaging/deb)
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
    [(list (or "--help" "-h" "help"))
     (displayln "Usage: raco waybill verify FILE SIZE SHA256")
     (displayln "       raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES")
     (displayln "       raco waybill build-deb ROOT DESTINATION")
     (displayln "Supply size and digest from independently authenticated metadata.")]
    [_ (error 'waybill "invalid arguments; use raco waybill --help")]))

