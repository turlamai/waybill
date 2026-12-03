#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/string waybill/packaging/flatpak)
  (define tmp (make-temporary-file "flatpak-test-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define manifest (build-path tmp "manifest.yml"))
      (define dest (build-path tmp "release.flatpak"))
      (display-to-file "fixture" manifest)
      (display-to-file "old" dest)
      (define calls '())
      (define (invoke failure)
        (set! calls '())
        (build-flatpak! manifest dest #:app-id "com.example.App"
                        #:architecture "aarch64" #:builder 'builder #:flatpak 'flatpak
                        #:run
                        (lambda (tool . args)
                          (set! calls (append calls (list tool)))
                          (check-not-false (member "--arch=aarch64" args))
                          (case tool
                            [(builder)
                             (check-equal? (simplify-path (current-directory))
                                           (simplify-path (path-only manifest)))
                             (define repo-arg
                               (for/first ([a args] #:when (string-prefix? a "--repo=")) a))
                             (make-directory* (substring repo-arg 7))]
                            [(flatpak)
                             (check-equal? (car args) "build-bundle")
                             (display-to-file "bundle" (list-ref args 3))])
                          (not (eq? failure tool)))))
      (for ([failure '(builder flatpak)])
        (check-exn #rx"failed" (lambda () (invoke failure)))
        (check-equal? (file->string dest) "old")
        (check-equal? (length (directory-list tmp)) 2))
      (check-equal? (invoke #f) dest)
      (check-equal? calls '(builder flatpak))
      (check-equal? (file->string dest) "bundle")
      (check-equal? (length (directory-list tmp)) 2))
    (lambda () (delete-directory/files tmp))))
