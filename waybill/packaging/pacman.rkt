#lang racket/base
(require racket/file racket/path racket/system racket/string)
(provide build-pacman!)

;; PKGBUILD is executable shell code, not a data-only manifest. Only invoke
;; this adapter with trusted recipes in an unprivileged, isolated build job.
;; Dependency installation, signing and repository publication are separate.
(define (build-pacman! recipe destination
                       #:makepkg [makepkg (find-executable-path "makepkg")]
                       #:run [run system*])
  (define source (simplify-path (path->complete-path recipe)))
  (unless (and (directory-exists? source)
               (file-exists? (build-path source "PKGBUILD")))
    (raise-argument-error 'build-pacman! "directory containing trusted PKGBUILD" recipe))
  (define target (simplify-path (path->complete-path destination)))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-pacman! "output must be outside recipe directory"))
  (unless makepkg (error 'build-pacman! "makepkg executable not found"))
  (make-parent-directory* target)
  (define stage #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! stage (make-temporary-file "waybill-pacman-~a" 'directory (path-only target))))
      (define output (build-path stage "packages"))
      (define work (build-path stage "recipe"))
      (make-directory output)
      (copy-directory/files source work)
      (define env (environment-variables-copy (current-environment-variables)))
      (environment-variables-set! env #"PKGDEST" (path->bytes output))
      (environment-variables-set! env #"BUILDDIR" (path->bytes (build-path stage "build")))
      (environment-variables-set! env #"SRCDEST" (path->bytes (build-path stage "sources")))
      (environment-variables-set! env #"SRCPKGDEST" (path->bytes output))
      (make-directory (build-path stage "build"))
      (make-directory (build-path stage "sources"))
      (unless (parameterize ([current-directory work]
                             [current-environment-variables env])
                (run makepkg "--noconfirm" "--nosign"))
        (error 'build-pacman! "makepkg failed"))
      (define artifacts
        (for/list ([p (in-list (directory-list output #:build? #t))]
                   #:when (and (file-exists? p) (not (link-exists? p))
                               (positive? (file-size p))
                               (regexp-match? #px"[.]pkg[.]tar([.](zst|xz|gz|bz2|lz|lrz|lzo|Z))?$"
                                              (path->string p))))
          p))
      ;; A split-package recipe needs a different multi-output API.
      (unless (= (length artifacts) 1)
        (error 'build-pacman! "expected exactly one package, got ~a" (length artifacts)))
      (define artifact (car artifacts))
      (define suffix
        (car (regexp-match #px"[.]pkg[.]tar([.](zst|xz|gz|bz2|lz|lrz|lzo|Z))?$"
                           (path->string artifact))))
      (unless (string-suffix? (path->string target) suffix)
        (error 'build-pacman! "destination must preserve package format ~a" suffix))
      (rename-file-or-directory artifact target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and stage (directory-exists? stage))
          (delete-directory/files stage))))))
