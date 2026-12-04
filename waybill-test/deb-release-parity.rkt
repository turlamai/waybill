#lang racket/base
(module+ test
  (require rackunit racket/file racket/port racket/string racket/system
           waybill/packaging/deb waybill-cli/commands)

  ;; Native artifact qualification, without installing anything on the host.
  (define tool (find-executable-path "dpkg-deb"))
  (when tool
    (define scratch (make-temporary-file "waybill-deb-parity-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define root (build-path scratch "payload"))
        (define control (build-path root "DEBIAN" "control"))
        (define payload (build-path root "usr" "share" "waybill-fixture"))
        (define artifact (build-path scratch "fixture.deb"))
        (make-directory* (build-path root "DEBIAN"))
        (make-directory* payload)
        (define (prepare version content)
          (display-to-file
           (format "Package: waybill-fixture\nVersion: ~a\nArchitecture: all\nMaintainer: Test <test@example.invalid>\nDescription: Waybill package parity fixture\n" version)
           control #:exists 'replace)
          (display-to-file content (build-path payload "version") #:exists 'replace))
        (define (field name)
          (string-trim
           (with-output-to-string
             (lambda ()
               (unless (system* tool "--field" artifact name)
                 (error 'deb-parity "cannot inspect package field ~a" name))))))
        (define (verify version content unpack)
          (check-equal? (field "Package") "waybill-fixture")
          (check-equal? (field "Version") version)
          (check-equal? (field "Architecture") "all")
          (check-true (system* tool "--extract" artifact unpack))
          (check-equal? (file->string (build-path unpack "usr" "share" "waybill-fixture" "version"))
                        content))
        ;; The library and independent CLI must preserve package identity
        ;; while allowing the same output path to be updated.
        (prepare "1.0-1" "first payload")
        (check-equal? (build-deb! root artifact) artifact)
        (verify "1.0-1" "first payload" (build-path scratch "v1"))
        (prepare "1.1-1" "second payload")
        (run-cli (vector "build-deb" (path->string root) (path->string artifact)))
        (verify "1.1-1" "second payload" (build-path scratch "v2"))
        ;; A native-tool rejection must not replace the last good artifact.
        (define previous (file->bytes artifact))
        (display-to-file "invalid control data\n" control #:exists 'replace)
        (check-exn #rx"build failed" (lambda () (build-deb! root artifact)))
        (check-equal? (file->bytes artifact) previous)
        (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                      '("fixture.deb" "payload" "v1" "v2")))
      (lambda () (delete-directory/files scratch)))))
