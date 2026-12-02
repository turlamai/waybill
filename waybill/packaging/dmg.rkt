#lang racket/base
(require racket/file racket/path racket/system racket/string)
(provide build-dmg!)

;; The caller supplies a prepared application bundle and its volume name.
;; ditto preserves macOS bundle symlinks and metadata; no signing is performed.
(define (build-dmg! app destination
                    #:volume-name volume-name
                    #:ditto [ditto (find-executable-path "ditto")]
                    #:hdiutil [hdiutil (find-executable-path "hdiutil")]
                    #:run [run system*])
  (define source (simplify-path (path->complete-path app)))
  (define target (simplify-path (path->complete-path destination)))
  (define name (file-name-from-path source))
  (unless (and (directory-exists? source) name
               (string-suffix? (path->string name) ".app"))
    (raise-argument-error 'build-dmg! "prepared .app directory" app))
  (unless (and (string? volume-name) (positive? (string-length volume-name)))
    (raise-argument-error 'build-dmg! "nonempty volume name" volume-name))
  (unless (and ditto hdiutil) (error 'build-dmg! "ditto and hdiutil are required"))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-dmg! "output must be outside the application bundle"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-dmg-~a" 'directory (path-only target))))
      (define root (build-path scratch "volume"))
      (make-directory root)
      (define copied (build-path root name))
      (unless (and (run ditto (path->string source) (path->string copied))
                   (directory-exists? copied))
        (error 'build-dmg! "ditto failed to stage application bundle"))
      (make-file-or-directory-link "/Applications" (build-path root "Applications"))
      (define output (build-path scratch "package.dmg"))
      (unless (run hdiutil "create" "-fs" "HFS+" "-format" "UDZO"
                   "-volname" volume-name "-srcfolder" (path->string root)
                   (path->string output))
        (error 'build-dmg! "hdiutil create failed"))
      (unless (and (file-exists? output) (not (link-exists? output))
                   (positive? (file-size output)))
        (error 'build-dmg! "hdiutil did not produce a nonempty DMG"))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and scratch (directory-exists? scratch))
          (delete-directory/files scratch))))))
