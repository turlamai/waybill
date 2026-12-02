#lang racket/base

(require racket/file racket/path racket/system)
(provide build-deb!)

;; The caller owns the staged filesystem and DEBIAN/control, including
;; legacy package identity, dependencies and maintainer scripts.
;; The builder owns the temporary output and publishes only on success.
(define (build-deb! root destination
                    #:dpkg-deb [tool (find-executable-path "dpkg-deb")]
                    #:run [run system*])
  (define source (path->complete-path root))
  (define target (path->complete-path destination))
  (unless (and (directory-exists? source)
               (file-exists? (build-path source "DEBIAN" "control")))
    (error 'build-deb! "prepared package root must contain DEBIAN/control"))
  (unless tool
    (error 'build-deb! "dpkg-deb was not found"))
  ;; Prevent temporary output from being included in the input payload.
  (define relative (find-relative-path (simplify-path source) (simplify-path target)))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-deb! "output must be outside the package root"))
  (make-parent-directory* target)
  (define staging #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! staging (make-temporary-file "waybill-deb-~a" 'directory (path-only target))))
      (define output (build-path staging "package.deb"))
      (unless (run tool "--root-owner-group" "--build"
                   (path->string source) (path->string output))
        (error 'build-deb! "dpkg-deb build failed"))
      (unless (and (file-exists? output) (positive? (file-size output)))
        (error 'build-deb! "dpkg-deb did not produce a nonempty package"))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (when (and staging (directory-exists? staging))
        (delete-directory/files staging)))))
