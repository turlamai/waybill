#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/system
           waybill/packaging/nsis waybill-cli/commands)

  (define compiler (find-executable-path "makensis"))
  (define extractor (or (find-executable-path "7z")
                        (find-executable-path "7zz")))
  (define required? (equal? (getenv "WAYBILL_REQUIRE_NATIVE_NSIS") "1"))
  (when (and required? (not (and compiler extractor)))
    (error 'native-nsis-test "makensis and 7-Zip are required"))
  (when (and compiler extractor)
    (define scratch (make-temporary-file "waybill-nsis-parity-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define script (build-path scratch "fixture.nsi"))
        (define payload (build-path scratch "version.txt"))
        (define artifact (build-path scratch "Fixture Setup.exe"))
        (define (prepare version content)
          (display-to-file content payload #:exists 'replace)
          (display-to-file
           (string-append
            "Unicode true\n"
            "Name \"Waybill Fixture\"\n"
            "OutFile \"${WAYBILL_OUTPUT}\"\n"
            "RequestExecutionLevel user\n"
            "InstallDir \"$LOCALAPPDATA\\WaybillFixture\"\n"
            "VIProductVersion \"" version ".0.0\"\n"
            "VIAddVersionKey \"ProductName\" \"Waybill Fixture\"\n"
            "VIAddVersionKey \"FileDescription\" \"Waybill Fixture\"\n"
            "VIAddVersionKey \"LegalCopyright\" \"Waybill fixture\"\n"
            "VIAddVersionKey \"FileVersion\" \"" version "\"\n"
            "SetCompressor /SOLID lzma\n"
            "Section\n"
            "SetOutPath \"$INSTDIR\"\n"
            "File \"version.txt\"\n"
            "SectionEnd\n")
           script #:exists 'replace))
        (define (verify content destination)
          (check-equal? (subbytes (file->bytes artifact) 0 2) #"MZ")
          ;; Extract only a known fixture; never execute the installer.
          (unless (system* extractor "x" "-y"
                           (string-append "-o" (path->string destination))
                           (path->string artifact))
            (error 'native-nsis-test "cannot extract generated NSIS artifact"))
          (define entries
            (find-files (lambda (p)
                          (and (file-exists? p)
                               (equal? (file-name-from-path p) (string->path "version.txt"))))
                        destination))
          (check-equal? (length entries) 1)
          (when (= (length entries) 1)
            (check-equal? (file->string (car entries)) content)))
        (prepare "1.0" "first payload")
        (check-equal? (build-nsis! script artifact #:makensis compiler) artifact)
        (verify "first payload" (build-path scratch "v1"))
        (prepare "1.1" "second payload")
        (run-cli (vector "build-nsis" (path->string script) (path->string artifact)))
        (verify "second payload" (build-path scratch "v2"))
        (define previous (file->bytes artifact))
        (display-to-file "!error \"intentional fixture failure\"\n" script #:exists 'replace)
        (check-exn #rx"makensis failed" (lambda () (build-nsis! script artifact #:makensis compiler)))
        (check-equal? (file->bytes artifact) previous)
        (check-equal? (sort (map path->string (directory-list scratch)) string<?)
                      '("Fixture Setup.exe" "fixture.nsi" "v1" "v2" "version.txt")))
      (lambda () (delete-directory/files scratch)))))
