#lang racket/base
(require racket/file racket/path racket/system)
(provide build-pkg!)

;; Build an unsigned component installer from a prepared filesystem root.
;; Distribution XML, scripts, signing and notarization are separate concerns.
(define (build-pkg! root destination
                    #:identifier identifier #:version version
                    #:install-location [location "/"]
                    #:pkgbuild [tool (find-executable-path "pkgbuild")]
                    #:run [run system*])
  (define source (simplify-path (path->complete-path root)))
  (define target (simplify-path (path->complete-path destination)))
  (unless (directory-exists? source)
    (raise-argument-error 'build-pkg! "prepared payload directory" root))
  (unless (and (string? identifier)
               (regexp-match? #px"^[A-Za-z0-9-]+(?:[.][A-Za-z0-9-]+)+$" identifier))
    (raise-argument-error 'build-pkg! "reverse-DNS package identifier" identifier))
  (unless (and (string? version) (regexp-match? #px"^[0-9]+(?:[.][0-9]+)*$" version))
    (raise-argument-error 'build-pkg! "numeric dotted package version" version))
  (unless (and (string? location) (regexp-match? #rx"^/" location))
    (raise-argument-error 'build-pkg! "absolute macOS install location" location))
  (unless tool (error 'build-pkg! "pkgbuild executable not found"))
  (define rel (find-relative-path source target))
  (unless (and (relative-path? rel) (pair? (explode-path rel))
               (eq? (car (explode-path rel)) 'up))
    (error 'build-pkg! "output must be outside prepared payload root"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-pkg-~a" 'directory (path-only target))))
      (define out (build-path scratch "package.pkg"))
      (unless (run tool "--root" (path->string source)
                   "--identifier" identifier "--version" version
                   "--install-location" location (path->string out))
        (error 'build-pkg! "pkgbuild failed"))
      (unless (and (file-exists? out) (not (link-exists? out)) (positive? (file-size out)))
        (error 'build-pkg! "expected nonempty pkg"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (when (and scratch (directory-exists? scratch))
        (delete-directory/files scratch)))))
