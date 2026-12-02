#lang racket/base
(module+ test
  (require rackunit racket/file waybill/signing/windows)
  (define scratch (make-temporary-file "authenticode-test-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define source (build-path scratch "input.msi"))
      (define dest (build-path scratch "published.msi"))
      (define cert (make-string 40 #\a))
      (display-to-file "unsigned" source)
      (display-to-file "old" dest)
      (define calls '())
      (define (invoke fail)
        (set! calls '())
        (sign-authenticode! source dest #:certificate-sha1 cert
          #:timestamp-url "https://timestamp.example.invalid"
          #:signtool 'fixture
          #:run (lambda (tool . args)
                  (set! calls (append calls (list (car args))))
                  (define file (car (reverse args)))
                  (when (equal? (car args) "sign")
                    (check-not-false (member cert args))
                    (display-to-file "signed" file #:exists 'replace))
                  (when (equal? (car args) "verify")
                    (check-equal? (file->string file) "signed")
                    (check-not-false (member "/tw" args)))
                  (not (equal? fail (car args))))))
      (for ([failure '("sign" "verify")])
        (check-exn #rx"failed" (lambda () (invoke failure)))
        (check-equal? (file->string dest) "old")
        (check-equal? (file->string source) "unsigned")
        (check-equal? (length (directory-list scratch)) 2))
      (check-equal? (invoke #f) dest)
      (check-equal? calls '("sign" "verify"))
      (check-equal? (file->string dest) "signed")
      (check-equal? (file->string source) "unsigned")
      (check-equal? (length (directory-list scratch)) 2))
    (lambda () (delete-directory/files scratch))))
