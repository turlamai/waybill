#lang racket/base
(module+ test
  (require rackunit racket/file racket/string racket/system
           waybill/packaging/pkg waybill-cli/commands)

  ;; macOS runners must exercise the native tools, not silently skip.
  (when (eq? (system-type 'os) 'macosx)
    (define pkgbuild
      (or (find-executable-path "pkgbuild") (error 'native-pkg-test "pkgbuild is required")))
    (define pkgutil
      (or (find-executable-path "pkgutil") (error 'native-pkg-test "pkgutil is required")))
    (define scratch (make-temporary-file "waybill-native-pkg-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define root (build-path scratch "payload"))
        (define artifact (build-path scratch "fixture.pkg"))
        (define identifier "com.waybill.fixture")
        (define location "/opt/waybill-fixture")
        (make-directory root)
        (define (prepare contents)
          (display-to-file contents (build-path root "version") #:exists 'replace))
        (define (verify version contents expanded)
          ;; Expand the component package and payload without installing it.
          (unless (system* pkgutil "--expand-full" artifact expanded)
            (error 'native-pkg-test "cannot expand generated component package"))
          (define metadata (file->string (build-path expanded "PackageInfo")))
          (check-true (string-contains? metadata "identifier=\"com.waybill.fixture\""))
          (check-true (string-contains? metadata (format "version=\"~a\"" version)))
          (check-regexp-match #rx"install-location=\"/opt/waybill-fixture/?\"" metadata)
          (check-equal? (file->string (build-path expanded "Payload" "version")) contents))
        (prepare "first payload")
        (check-equal? (build-pkg! root artifact
                                 #:identifier identifier #:version "1.0"
                                 #:install-location location #:pkgbuild pkgbuild)
                      artifact)
        (verify "1.0" "first payload" (build-path scratch "v1"))
        (prepare "second payload")
        (run-cli (vector "build-pkg" (path->string root) (path->string artifact)
                         identifier "1.1" location))
        (verify "1.1" "second payload" (build-path scratch "v2"))
        (define previous (file->bytes artifact))
        (check-exn exn:fail:contract?
                   (lambda ()
                     (build-pkg! root artifact #:identifier "invalid"
                                 #:version "1.2" #:install-location location
                                 #:pkgbuild pkgbuild)))
        (check-equal? (file->bytes artifact) previous)
        (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                      '("fixture.pkg" "payload" "v1" "v2")))
      (lambda () (delete-directory/files scratch)))))
