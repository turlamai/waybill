#lang racket/base
(module+ test
  (require rackunit racket/file racket/system waybill/packaging/deb)
  (define scratch (make-temporary-file "waybill-deb-test-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define root (build-path scratch "root"))
      (define dest (build-path scratch "app.deb"))
      (make-directory* (build-path root "DEBIAN"))
      (display-to-file
       "Package: waybill-fixture\nVersion: 1.0-1\nArchitecture: all\nMaintainer: Test <test@example.invalid>\nDescription: Waybill fixture\n"
       (build-path root "DEBIAN" "control"))
      (display-to-file "old" dest)
      (define (fake-run tool flag build source output)
        (check-equal? (list flag build) '("--root-owner-group" "--build"))
        (check-equal? source (path->string root))
        (display-to-file "new" output)
        #t)
      (check-equal? (build-deb! root dest #:dpkg-deb 'fake #:run fake-run) dest)
      (check-equal? (file->string dest) "new")
      (check-exn #rx"build failed"
                 (lambda () (build-deb! root dest #:dpkg-deb 'fake #:run (lambda args #f))))
      (check-exn #rx"nonempty"
                 (lambda () (build-deb! root dest #:dpkg-deb 'fake #:run (lambda args #t))))
      (check-exn #rx"outside"
                 (lambda () (build-deb! root (build-path root "inside.deb") #:dpkg-deb 'fake #:run fake-run)))
      (check-equal? (file->string dest) "new")
      (check-equal? (length (directory-list scratch)) 2)
      (when (find-executable-path "dpkg-deb")
        (check-equal? (build-deb! root dest) dest)
        (check-true (system* (find-executable-path "dpkg-deb") "--info" (path->string dest)))))
    (lambda () (delete-directory/files scratch))))
