#lang racket/base
(require racket/file racket/match racket/string
         waybill/manifest/envelope waybill/manifest/ed25519
         waybill/signing/gpg waybill/signing/windows waybill/signing/macos)
(provide signature-command-specs dispatch-signature-command exn:fail:envelope-rejected?)

(struct exn:fail:envelope-rejected exn:fail () #:transparent)
(define (reject-envelope)
  (raise (exn:fail:envelope-rejected "signed envelope rejected"
                                     (current-continuation-marks))))

(define signature-command-specs
  (list
   (hasheq 'name "verify-envelope"
           'arguments '("ENVELOPE" "KEY_ID" "PUBLIC_KEY_FILE" "MAX_BYTES")
           'algorithm "ed25519" 'public_key_bytes 32
           'maximum_envelope_bytes default-envelope-maximum-bytes
           'mutates_files #f 'explicit_trusted_key_required #t)
   (hasheq 'name "sign-gpg"
           'arguments '("ARTIFACT" "DESTINATION" "KEY")
           'optional_arguments '("--homedir" "DIRECTORY")
           'native_tools '("gpg") 'mutates_files #t
           'preconfigured_credentials_required #t 'accepts_passphrase #f)
   (hasheq 'name "sign-authenticode"
           'arguments '("SOURCE" "DESTINATION" "CERTIFICATE_SHA1" "TIMESTAMP_URL")
           'native_tools '("signtool.exe") 'mutates_files #t
           'preconfigured_credentials_required #t 'accepts_passphrase #f
           'requires_network #t)
   (hasheq 'name "sign-notarize-dmg"
           'arguments '("SOURCE" "DESTINATION" "IDENTITY" "NOTARY_PROFILE")
           'native_tools '("codesign" "xcrun") 'mutates_files #t
           'preconfigured_credentials_required #t 'accepts_passphrase #f
           'requires_network #t)))

(define (nonempty? value) (positive? (string-length value)))

(define (verify-envelope path key-id public-key-path limit)
  ;; Bound the key read even for a mistakenly supplied large file.
  (define key
    (call-with-input-file public-key-path
      (lambda (in) (read-bytes 33 in)) #:mode 'binary))
  (unless (and (bytes? key) (= (bytes-length key) 32))
    (error 'verify-envelope "expected a raw 32-byte public key"))
  (define length
    (call-with-input-file path
      (lambda (in)
        (with-handlers ([exn:fail:filesystem? raise]
                        [exn:fail? (lambda (_) (reject-envelope))])
          (verify-ed25519-envelope
           in (lambda (id) (and (string=? id key-id) key))
           bytes-length #:maximum-bytes limit)))
      #:mode 'binary))
  (hasheq 'command "verify-envelope" 'verified #t
          'algorithm "ed25519" 'payload_bytes length))

(define (sign-gpg artifact destination key [home #f])
  (gpg-detach-sign! artifact destination #:key key #:homedir home)
  (hasheq 'command "sign-gpg" 'signed #t 'format "openpgp-detached"))

(define (dispatch-signature-command args invalid size-value)
  (match args
    [(list "verify-envelope" envelope key-id public-key maximum)
     (define limit (size-value maximum))
     (unless (and (nonempty? key-id)
                  (<= 1 limit default-envelope-maximum-bytes))
       (invalid))
     (verify-envelope envelope key-id public-key limit)]
    [(list "sign-gpg" artifact destination key)
     (unless (nonempty? key) (invalid))
     (sign-gpg artifact destination key)]
    [(list "sign-gpg" artifact destination key "--homedir" home)
     (unless (and (nonempty? key) (nonempty? home)) (invalid))
     (sign-gpg artifact destination key home)]
    [(list "sign-authenticode" source destination certificate timestamp)
     (unless (and (regexp-match? #px"^[0-9A-Fa-f]{40}$" certificate)
                  (regexp-match? #px"^https?://[^[:space:]]+$" timestamp))
       (invalid))
     (sign-authenticode! source destination #:certificate-sha1 certificate
                         #:timestamp-url timestamp)
     (hasheq 'command "sign-authenticode" 'signed #t 'format "authenticode"
             'native_verified #t)]
    [(list "sign-notarize-dmg" source destination identity profile)
     (unless (and (not (member (string-trim identity) '("" "-")))
                  (nonempty? (string-trim profile)))
       (invalid))
     (sign-notarize-dmg! source destination #:identity identity #:notary-profile profile)
     (hasheq 'command "sign-notarize-dmg" 'signed #t 'format "dmg"
             'native_verified #t 'notarized #t 'stapled #t)]
    [_ #f]))
