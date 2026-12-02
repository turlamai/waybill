#lang racket/base
(module+ test
  (require rackunit racket/file racket/path waybill/packaging/dmg)
  ;; Windows may require special privileges to create symbolic links.
  (unless (eq? (system-type 'os) 'windows)
    (define scratch (make-temporary-file "dmg-test-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define app (build-path scratch "Fixture.app"))
        (define dest (build-path scratch "Fixture.dmg"))
        (make-directory app)
        (display-to-file "payload" (build-path app "file"))
        (display-to-file "old" dest)
        (define (runner ok?)
          (lambda (tool . args)
            (case tool
              [(ditto)
               (check-equal? (car args) (path->string app))
               (copy-directory/files (car args) (cadr args))
               #t]
              [(hdiutil)
               (check-equal? (take-prefix args 8)
                             '("create" "-fs" "HFS+" "-format" "UDZO"
                               "-volname" "Fixture" "-srcfolder"))
               (define root (list-ref args 8))
               (check-true (link-exists? (build-path root "Applications")))
               (check-equal? (file->string (build-path root "Fixture.app" "file")) "payload")
               (display-to-file "new" (list-ref args 9))
               ok?])))
        (check-exn #rx"failed"
                   (lambda ()
                     (build-dmg! app dest #:volume-name "Fixture"
                                 #:ditto 'ditto #:hdiutil 'hdiutil #:run (runner #f))))
        (check-equal? (file->string dest) "old")
        (check-equal? (build-dmg! app dest #:volume-name "Fixture"
                                  #:ditto 'ditto #:hdiutil 'hdiutil #:run (runner #t)) dest)
        (check-equal? (file->string dest) "new")
        (check-equal? (length (directory-list scratch)) 2))
      (lambda () (delete-directory/files scratch)))))
(define (take-prefix xs n)
  (for/list ([x (in-list xs)] [_ (in-range n)]) x))
