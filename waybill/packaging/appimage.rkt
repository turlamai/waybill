#lang racket/base
(require racket/file racket/path racket/system)
(provide build-appimage!)

;; AppDir layout, runtime libraries, icons and AppRun belong to the caller.
;; The builder owns tool execution, environment isolation and publication.
(define (build-appimage! appdir destination
                         #:appimagetool [tool (find-executable-path "appimagetool")]
                         #:run [run system*])
  (define source (simplify-path (path->complete-path appdir)))
  (define target (simplify-path (path->complete-path destination)))
  (unless (and (directory-exists? source)
               (file-exists? (build-path source "AppRun")))
    (error 'build-appimage! "prepared AppDir must contain AppRun"))
  (unless tool (error 'build-appimage! "appimagetool was not found"))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-appimage! "output must be outside AppDir"))
  (make-parent-directory* target)
  (define staging #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! staging (make-temporary-file "waybill-appimage-~a" 'directory (path-only target))))
      (define output (build-path staging "package.AppImage"))
      (define env (environment-variables-copy (current-environment-variables)))
      (environment-variables-set! env #"APPIMAGE_EXTRACT_AND_RUN" #"1")
      (unless (parameterize ([current-environment-variables env])
                (run tool (path->string source) (path->string output)))
        (error 'build-appimage! "appimagetool failed"))
      (unless (and (file-exists? output) (not (link-exists? output))
                   (positive? (file-size output)))
        (error 'build-appimage! "appimagetool did not produce a nonempty regular file"))
      (unless (eq? (system-type 'os) 'windows)
        (file-or-directory-permissions output #o755))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and staging (directory-exists? staging))
          (delete-directory/files staging))))))
