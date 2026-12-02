#lang racket/base
(module+ test
  (require rackunit racket/file waybill/signing/macos)
  (define scratch (make-temporary-file "notary-test-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define source (build-path scratch "input.dmg"))
      (define dest (build-path scratch "published.dmg"))
      (display-to-file "unsigned" source)
      (display-to-file "old" dest)
      (define calls '())
      (define (runner fail-at)
        (lambda (tool . args)
          (set! calls (append calls (list (cons tool args))))
          (when (equal? (car args) "--force")
            (display-to-file "signed" (list-ref args 4) #:exists 'replace))
          (not (= (length calls) fail-at))))
      (define (invoke fail-at)
        (set! calls '())
        (sign-notarize-dmg! source dest #:identity "Developer ID Fixture"
                            #:notary-profile "fixture"
                            #:codesign 'codesign #:xcrun 'xcrun
                            #:run (runner fail-at)))
      (for ([n (in-range 1 7)])
        (check-exn #rx"failed" (lambda () (invoke n)))
        (check-equal? (length calls) n)
        (check-equal? (file->string dest) "old")
        (check-equal? (file->string source) "unsigned")
        (check-equal? (length (directory-list scratch)) 2))
      (check-equal? (invoke 0) dest)
      (check-equal? (map cadr calls)
                    '("--force" "--verify" "notarytool" "stapler" "stapler" "--verify"))
      (check-equal? (file->string dest) "signed")
      (check-equal? (file->string source) "unsigned")
      (check-equal? (length (directory-list scratch)) 2))
    (lambda () (delete-directory/files scratch))))
