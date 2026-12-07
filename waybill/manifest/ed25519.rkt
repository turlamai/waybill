#lang racket/base
(require (prefix-in ed: ed25519)
         waybill/manifest/envelope)
(provide verify-ed25519-envelope)

;; The resolver returns a trusted 32-byte raw public key or #f.
;; Keep production private-key operations in the caller's native provider.
(define (verify-ed25519-envelope input resolve-key parse
                                 #:maximum-bytes [maximum-bytes default-envelope-maximum-bytes])
  (verify-signed-envelope
   input resolve-key
   (lambda (key payload signature)
     (and (bytes? key) (= (bytes-length key) ed:public-key-length)
          (ed:verify payload signature key)))
   parse #:maximum-bytes maximum-bytes))
