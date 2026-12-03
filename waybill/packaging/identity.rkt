#lang racket/base

(require file/sha1 racket/string)
(provide rivet-legacy-upgrade-code glaze-legacy-upgrade-code check-upgrade-code)

;; Legacy algorithms extracted from Rivet and Glaze (MIT). Do not replace
;; existing product identities or choose a new identity implicitly.
(define upgrade-code-namespace
  "b2a3c0de5f4e4a678b2c1d0e9f6a7b88")

(define (digest->hex digest)
  (string-append*
   (for/list ([byte (in-bytes digest)])
     (string (string-ref "0123456789abcdef" (quotient byte 16))
             (string-ref "0123456789abcdef" (remainder byte 16))))))

(define (rivet-legacy-upgrade-code identifier)
  (define digest
    (sha256-bytes (bytes-append (string->bytes/utf-8 upgrade-code-namespace)
                                (string->bytes/utf-8 identifier))))
  (define hex (digest->hex digest))
  (define variant
    (string-ref "89ab" (remainder (string->number (substring hex 16 17) 16) 4)))
  (string-append (substring hex 0 8) "-" (substring hex 8 12) "-"
                 "5" (substring hex 13 16) "-"
                 (string variant) (substring hex 17 20) "-"
                 (substring hex 20 32)))

(define (glaze-legacy-upgrade-code identifier)
  (define digest (subbytes (sha1-bytes (open-input-string identifier)) 0 16))
  (bytes-set! digest 6 (bitwise-ior #x50 (bitwise-and #x0f (bytes-ref digest 6))))
  (bytes-set! digest 8 (bitwise-ior #x80 (bitwise-and #x3f (bytes-ref digest 8))))
  (define hex (string-upcase (bytes->hex-string digest)))
  (format "{~a-~a-~a-~a-~a}"
          (substring hex 0 8)
          (substring hex 8 12)
          (substring hex 12 16)
          (substring hex 16 20)
          (substring hex 20 32)))

(define upgrade-code-pattern #px"^(?:\\{([0-9A-Fa-f-]{36})\\}|([0-9A-Fa-f-]{36}))$")
(define upgrade-code-hex-pattern
  #px"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")

(define (check-upgrade-code who code)
  (define match (and (string? code) (regexp-match upgrade-code-pattern code)))
  (define hex (and match (or (cadr match) (caddr match))))
  (unless (and hex (regexp-match? upgrade-code-hex-pattern hex))
    (raise-argument-error who "upgrade-code-string?" code))
  (format "{~a}" (string-upcase hex)))
