#lang racket/base
(module+ test
  (require rackunit racket/file racket/tcp waybill)
  (define root (make-temporary-file "waybill-connect-~a" 'directory))
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define owner (make-custodian))
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (display-to-file "old" dest)
      (define listener
        (parameterize ([current-custodian owner])
          (tcp-listen 0 4 #t "127.0.0.1")))
      (define-values (_host port _remote-host _remote-port)
        (tcp-addresses listener #t))
      (define url (format "https://127.0.0.1:~a/artifact" port))
      ;; Accept the TCP connection but never answer the TLS handshake.
      ;; The bounded connection/header phase must fail before the much
      ;; longer body stall and total deadlines.
      (parameterize ([current-custodian owner])
        (thread
         (lambda ()
           (define-values (in out) (tcp-accept listener))
           (sync never-evt))))
      (for ([invalid (in-list '(0 -1 +inf.0 +nan.0 "1"))])
        (check-exn exn:fail:contract?
          (lambda ()
            (download-artifact! url dest #:size 3 #:sha256 digest #:maximum-bytes 3
                                #:connect-timeout-seconds invalid))))
      (check-exn #rx"connection/response header deadline exceeded"
        (lambda ()
          (download-artifact! url dest #:size 3 #:sha256 digest #:maximum-bytes 3
                              #:connect-timeout-seconds 1
                              #:stall-timeout-seconds 20
                              #:total-timeout-seconds 30)))
      (check-equal? (file->string dest) "old")
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda ()
      (custodian-shutdown-all owner)
      (delete-directory/files root))))
