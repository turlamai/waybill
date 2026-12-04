#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/system
           waybill/packaging/dmg waybill-cli/commands)

  (when (eq? (system-type 'os) 'macosx)
    (define (required-tool name)
      (or (find-executable-path name)
          (error 'native-dmg-test "required macOS tool missing: ~a" name)))
    (define hdiutil (required-tool "hdiutil"))
    (define ditto (required-tool "ditto"))
    (define du (required-tool "du"))
    (define scratch (make-temporary-file "waybill-native-dmg-~a" 'directory))
    (define mount-pending? #f)
    (define (run! tool . args)
      (unless (apply system* tool args)
        (error 'native-dmg-test "native command failed: ~a ~a" tool args)))
    ;; A failed detach must not be followed by recursive cleanup of a live
    ;; mount. The sized builder also leaves its own mount-pending marker.
    (define (builder-mount-pending?)
      (for/or ([entry (in-list (directory-list scratch #:build? #t))])
        (and (directory-exists? entry)
             (not (link-exists? entry))
             (regexp-match? #rx"^waybill-dmg-" (path->string (file-name-from-path entry)))
             (file-exists? (build-path entry "mount-pending")))))
    (dynamic-wind
      void
      (lambda ()
        (define app (build-path scratch "Fixture.app"))
        (define contents (build-path app "Contents"))
        (define resources (build-path contents "Resources"))
        (define image (build-path scratch "Fixture.dmg"))
        (define mount (build-path scratch "inspection"))
        (make-directory* resources)
        (make-directory mount)
        (define (prepare version payload)
          (display-to-file
           (string-append
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            "<plist version=\"1.0\"><dict>"
            "<key>CFBundleIdentifier</key><string>com.waybill.fixture</string>"
            "<key>CFBundlePackageType</key><string>APPL</string>"
            "<key>CFBundleVersion</key><string>" version "</string>"
            "</dict></plist>\n")
           (build-path contents "Info.plist") #:exists 'replace)
          (display-to-file payload (build-path resources "version") #:exists 'replace))
        (define (inspect version payload)
          (run! hdiutil "verify" (path->string image))
          (dynamic-wind
            void
            (lambda ()
              (parameterize-break #f
                (set! mount-pending? #t)
                (run! hdiutil "attach" (path->string image)
                      "-readonly" "-nobrowse" "-noautoopen"
                      "-mountpoint" (path->string mount)))
              (define mounted-app (build-path mount "Fixture.app"))
              (check-equal?
               (file->bytes (build-path mounted-app "Contents" "Info.plist"))
               (file->bytes (build-path contents "Info.plist")))
              (check-equal?
               (file->string (build-path mounted-app "Contents" "Resources" "version"))
               payload)
              (check-regexp-match
               (regexp (string-append "<key>CFBundleVersion</key><string>" version "</string>"))
               (file->string (build-path mounted-app "Contents" "Info.plist")))
              (define applications (build-path mount "Applications"))
              (check-true (link-exists? applications))
              (check-equal? (resolve-path applications) (string->path "/Applications")))
            (lambda ()
              (parameterize-break #f
                (when mount-pending?
                  (unless
                      (let retry ([remaining 5])
                        (cond
                          [(system* hdiutil "detach" (path->string mount)) #t]
                          [(= remaining 1) #f]
                          [else (sleep 1) (retry (sub1 remaining))]))
                    (error 'native-dmg-test "detach failed; preserved staging at ~a" scratch))
                  (set! mount-pending? #f))))))
        (prepare "1.0" "first payload")
        (check-equal? (build-dmg! app image #:volume-name "Waybill Fixture"
                                 #:hdiutil hdiutil #:ditto ditto #:du du)
                      image)
        (inspect "1.0" "first payload")
        (prepare "1.1" "second payload")
        (run-cli (vector "build-dmg" (path->string app) (path->string image)
                         "Waybill Fixture" "sized"))
        (inspect "1.1" "second payload")
        (define previous (file->bytes image))
        (check-exn exn:fail:contract?
                   (lambda () (build-dmg! app image #:volume-name "")))
        (check-equal? (file->bytes image) previous)
        (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                      '("Fixture.app" "Fixture.dmg" "inspection")))
      (lambda ()
        (parameterize-break #f
          (unless (or mount-pending? (builder-mount-pending?))
            (delete-directory/files scratch)))))))
