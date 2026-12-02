#lang racket/base
(require racket/file racket/path racket/system)
(provide build-snap!)

;; Pack a prepared Snap filesystem. snapcraft project builds, confinement
;; policy and store credentials remain caller-owned.
(define (build-snap! root destination
                     #:snap [snap (find-executable-path "snap")]
                     #:run [run system*])
  (define source (simplify-path (path->complete-path root)))
  (define target (simplify-path (path->complete-path destination)))
  (unless (and (directory-exists? source)
               (file-exists? (build-path source "meta" "snap.yaml")))
    (error 'build-snap! "prepared snap root must contain meta/snap.yaml"))
  (unless snap (error 'build-snap! "snap executable not found"))
  (define rel (find-relative-path source target))
  (unless (and (relative-path? rel) (pair? (explode-path rel))
               (eq? (car (explode-path rel)) 'up))
    (error 'build-snap! "output must be outside prepared snap root"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-snap-~a" 'directory (path-only target))))
      (define out (build-path scratch "package.snap"))
      (unless (run snap "pack" (path->string source)
                   (string-append "--filename=" (path->string out)))
        (error 'build-snap! "snap pack failed"))
      (unless (and (file-exists? out) (not (link-exists? out)) (positive? (file-size out)))
        (error 'build-snap! "expected nonempty snap package"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (when (and scratch (directory-exists? scratch))
        (delete-directory/files scratch)))))
