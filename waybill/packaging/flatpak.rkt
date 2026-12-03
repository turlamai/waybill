#lang racket/base
(require racket/file racket/path racket/system)
(provide build-flatpak!)

;; The manifest is trusted executable build input. Its runtime, SDK, source
;; dependencies, sandbox permissions and app identity belong to the caller.
;; Relative source paths resolve against the original manifest directory.
;; Flatpak owns subsequent updates; this is not a portable install target.
(define (build-flatpak! manifest destination
                        #:app-id app-id
                        #:branch [branch "stable"]
                        #:architecture [arch #f]
                        #:builder [builder (find-executable-path "flatpak-builder")]
                        #:flatpak [flatpak (find-executable-path "flatpak")]
                        #:run [run system*])
  (unless (and (string? app-id)
               (regexp-match? #px"^[A-Za-z][A-Za-z0-9_-]*(?:\\.[A-Za-z][A-Za-z0-9_-]*)+$" app-id))
    (raise-argument-error 'build-flatpak! "reverse-DNS application ID" app-id))
  (unless (and (string? branch) (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9._-]*$" branch))
    (raise-argument-error 'build-flatpak! "Flatpak branch name" branch))
  (unless (member arch '(#f "x86_64" "aarch64" "i386" "arm"))
    (raise-argument-error 'build-flatpak! "supported Flatpak architecture or #f" arch))
  (unless (and builder flatpak)
    (error 'build-flatpak! "flatpak and flatpak-builder are required"))
  (define input (path->complete-path manifest))
  (define target (path->complete-path destination))
  (unless (and (file-exists? input) (not (link-exists? input)))
    (raise-argument-error 'build-flatpak! "existing manifest file" manifest))
  (when (or (equal? (simplify-path input) (simplify-path target))
            (and (file-exists? target)
                 (equal? (file-or-directory-identity input)
                         (file-or-directory-identity target))))
    (error 'build-flatpak! "destination must not alias manifest"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-flatpak-~a" 'directory (path-only target))))
      (define repo (build-path scratch "repo"))
      (define build (build-path scratch "build"))
      (define state (build-path scratch "state"))
      (define out (build-path scratch "package.flatpak"))
      (define arch-args (if arch (list (string-append "--arch=" arch)) '()))
      (parameterize ([current-directory (path-only input)])
        (unless (apply run builder
                       (append (list "--user" "--force-clean" "--disable-rofiles-fuse"
                                     (string-append "--repo=" (path->string repo))
                                     (string-append "--state-dir=" (path->string state)))
                               arch-args
                               (list (path->string build) (path->string input))))
          (error 'build-flatpak! "flatpak-builder failed")))
      (unless (directory-exists? repo)
        (error 'build-flatpak! "flatpak-builder did not export a repository"))
      (unless (apply run flatpak
                     (append (list "build-bundle") arch-args
                             (list (path->string repo) (path->string out) app-id branch)))
        (error 'build-flatpak! "flatpak build-bundle failed"))
      (unless (and (file-exists? out) (not (link-exists? out)) (positive? (file-size out)))
        (error 'build-flatpak! "expected nonempty Flatpak bundle"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and scratch (directory-exists? scratch))
          (delete-directory/files scratch))))))
