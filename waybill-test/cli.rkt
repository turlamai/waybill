#lang racket/base
(module+ test
  (require rackunit racket/file waybill-cli/commands)
  (define path (make-temporary-file "waybill-cli-test-~a"))
  (dynamic-wind
    void
    (lambda ()
      (display-to-file "abc" path #:exists 'replace)
      (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
      (define out (open-output-string))
      (parameterize ([current-output-port out])
        (run-cli (vector "--help"))
        (run-cli (vector "verify" (path->string path) "3" digest)))
      (check-regexp-match #rx"Usage: raco waybill" (get-output-string out))
      (check-regexp-match #rx"Artifact verified" (get-output-string out))
      (check-regexp-match #rx"--ca-file PEM_FILE" (get-output-string out))
      (check-exn #rx"size must"
                 (lambda () (run-cli (vector "download" "https://localhost" (path->string path)
                                             "-1" digest "3" "--ca-file" "unused.pem"))))
      (for ([extra (in-list '(("--ca-file") ("--insecure") ("--ca-file" "a.pem" "extra")))])
        (check-exn #rx"invalid arguments"
                   (lambda () (run-cli (list->vector
                                        (append (list "download" "https://localhost"
                                                      (path->string path) "3" digest "3")
                                                extra))))))
      (check-equal? (file->bytes path) #"abc")
      (for ([target '("deb" "rpm" "appimage" "flatpak" "snap" "msi" "nsis" "dmg" "pkg" "archive" "msix" "msix-bundle" "pacman")])
        (check-regexp-match (regexp (string-append "build-" target)) (get-output-string out))
        (check-exn #rx"invalid arguments" (lambda () (run-cli (vector (string-append "build-" target))))))
      (check-exn #rx"trusted PKGBUILD"
                 (lambda () (run-cli (vector "build-pacman" (path->string path) "out.pkg.tar.zst"))))
      (check-exn #rx"unsupported archive format"
                 (lambda () (run-cli (vector "build-archive" "root" "out" "rar" "contents"))))
      (check-exn #rx"unsupported archive layout"
                 (lambda () (run-cli (vector "build-archive" "root" "out" "zip" "invalid"))))
      (check-regexp-match #rx"VOLUME_NAME \\[sized\\]" (get-output-string out))
      (check-exn #rx"SHA-256" (lambda () (run-cli (vector "verify" (path->string path) "3" (make-string 64 #\0)))))
      (for ([bad '("-1" "1/2" "#x3" "3.0")])
        (check-exn #rx"size must" (lambda () (run-cli (vector "verify" (path->string path) bad digest)))))
      (check-exn #rx"invalid arguments" (lambda () (run-cli (vector "unknown")))))
    (lambda () (delete-file path))))
