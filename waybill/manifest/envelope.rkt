#lang racket/base
(require json net/base64 racket/list racket/port)
(provide write-signed-envelope verify-signed-envelope
         default-envelope-maximum-bytes)

(define default-envelope-maximum-bytes (* 4 1024 1024))

(define (encode value)
  (bytes->string/utf-8 (base64-encode value #"")))

(define (decode value)
  (unless (string? value)
    (error 'verify-signed-envelope "expected base64 text"))
  (define decoded (base64-decode (string->bytes/utf-8 value)))
  (unless (string=? value (encode decoded))
    (error 'verify-signed-envelope "noncanonical base64"))
  decoded)

(define (write-signed-envelope payload key-id sign
                               [out (current-output-port)])
  (unless (bytes? payload)
    (raise-argument-error 'write-signed-envelope "bytes?" payload))
  (unless (and (string? key-id) (positive? (string-length key-id)))
    (raise-argument-error 'write-signed-envelope "nonempty key ID" key-id))
  (define signature (sign payload))
  (unless (and (bytes? signature) (= (bytes-length signature) 64))
    (error 'write-signed-envelope "expected a 64-byte Ed25519 signature"))
  (write-json
   (hasheq 'schema 1 'payload (encode payload)
           'signature (hasheq 'algorithm "ed25519" 'key_id key-id
                              'value (encode signature))) out)
  (newline out))

(define (exact-fields? object fields)
  (and (hash? object)
       (= (hash-count object) (length fields))
       (andmap (lambda (field) (hash-has-key? object field)) fields)))

;; Caller provides an explicitly trusted key lookup and Ed25519 verifier.
;; Payload parsing is intentionally inaccessible until verification succeeds.
(define (verify-signed-envelope input resolve-key verify parse
                                #:maximum-bytes [maximum-bytes default-envelope-maximum-bytes])
  (unless (exact-positive-integer? maximum-bytes)
    (raise-argument-error 'verify-signed-envelope "exact-positive-integer?" maximum-bytes))
  ;; Read at most one byte beyond the configured limit before parsing JSON.
  ;; The caller retains ownership of the original input port.
  (define raw (read-bytes (add1 maximum-bytes) input))
  (when (and (bytes? raw) (> (bytes-length raw) maximum-bytes))
    (error 'verify-signed-envelope "manifest exceeds configured byte limit"))
  (define bounded (open-input-bytes (if (eof-object? raw) #"" raw)))
  (define wrapper (read-json bounded))
  (unless (and (exact-fields? wrapper '(schema payload signature))
               (equal? (hash-ref wrapper 'schema) 1)
               (eof-object? (read-json bounded)))
    (error 'verify-signed-envelope "invalid signed manifest wrapper"))
  (define signature (hash-ref wrapper 'signature))
  (unless (and (exact-fields? signature '(algorithm key_id value))
               (equal? (hash-ref signature 'algorithm) "ed25519"))
    (error 'verify-signed-envelope "invalid signature metadata"))
  (define key-id (hash-ref signature 'key_id))
  (unless (and (string? key-id) (positive? (string-length key-id)))
    (error 'verify-signed-envelope "invalid key ID"))
  (define key (resolve-key key-id))
  (unless key (error 'verify-signed-envelope "untrusted signing key"))
  (define payload (decode (hash-ref wrapper 'payload)))
  (define sig (decode (hash-ref signature 'value)))
  (unless (and (= (bytes-length sig) 64)
               (eq? #t (verify key payload sig)))
    (error 'verify-signed-envelope "Ed25519 manifest signature verification failed"))
  (parse payload))
