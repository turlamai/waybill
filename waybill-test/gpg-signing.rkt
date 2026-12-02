#lang racket/base
(module+ test
  (require rackunit racket/file waybill/signing/gpg)
  (define scratch (make-temporary-file "gpg-test-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define artifact (build-path scratch "artifact"))
      (define dest (build-path scratch "artifact.asc"))
      (display-to-file "payload" artifact)
      (display-to-file "old" dest)
      (define (runner ok?)
        (lambda (tool . args)
          (check-false (member "fixture-secret" args))
          (check-not-false (member "--passphrase-fd" args))
          (check-equal? (read-line) "fixture-secret")
          (define output (cadr (member "--output" args)))
          (display-to-file "new" output)
          ok?))
      (check-exn #rx"signing failed"
                 (lambda ()
                   (gpg-detach-sign! artifact dest #:key "fixture"
                     #:passphrase "fixture-secret" #:gpg 'fixture #:run (runner #f))))
      (check-equal? (file->string dest) "old")
      (check-equal? (gpg-detach-sign! artifact dest #:key "fixture"
                      #:passphrase "fixture-secret" #:gpg 'fixture #:run (runner #t)) dest)
      (check-equal? (file->string dest) "new")
      (check-equal? (file->string artifact) "payload")
      (check-exn #rx"must differ"
                 (lambda () (gpg-detach-sign! artifact artifact #:key "fixture" #:gpg 'fixture)))
      (check-equal? (length (directory-list scratch)) 2))
    (lambda () (delete-directory/files scratch))))
