#lang racket/base
(require racket/file racket/path racket/string racket/system)
(provide build-rpm!)

;; Caller supplies trusted spec text and a prepared filesystem tree.
;; The spec may reference %{_topdir}/STAGED. Do not run untrusted specs.
(define (build-rpm! root spec destination
                    #:rpmbuild [tool (find-executable-path "rpmbuild")]
                    #:run [run system*])
  (unless (directory-exists? root)
    (raise-argument-error 'build-rpm! "prepared payload directory" root))
  (unless (file-exists? spec)
    (raise-argument-error 'build-rpm! "existing spec file" spec))
  (unless tool (error 'build-rpm! "rpmbuild was not found"))
  (define source (simplify-path (path->complete-path root)))
  (define target (simplify-path (path->complete-path destination)))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-rpm! "output must be outside the payload root"))
  (make-parent-directory* target)
  (define top #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! top (make-temporary-file "waybill-rpm-~a" 'directory (path-only target))))
      (for ([dir '("BUILD" "BUILDROOT" "RPMS" "SOURCES" "SPECS" "SRPMS" "rpmdb")])
        (make-directory (build-path top dir)))
      (copy-directory/files source (build-path top "STAGED"))
      (define spec-copy (build-path top "SPECS" "package.spec"))
      (copy-file spec spec-copy)
      (define rpms (build-path top "RPMS"))
      (unless (run tool "-bb"
                   (string-append "--define=_topdir " (path->string top))
                   (string-append "--define=_dbpath " (path->string (build-path top "rpmdb")))
                   (string-append "--define=_rpmdir " (path->string rpms))
                   (path->string spec-copy))
        (error 'build-rpm! "rpmbuild failed"))
      (define outputs
        (find-files (lambda (p)
                      (and (file-exists? p)
                           (not (link-exists? p))
                           (string-suffix? (path->string p) ".rpm")))
                    rpms))
      (unless (and (= (length outputs) 1) (positive? (file-size (car outputs))))
        (error 'build-rpm! "expected exactly one nonempty binary RPM"))
      (rename-file-or-directory (car outputs) target #t)
      destination)
    (lambda ()
      (when (and top (directory-exists? top))
        (delete-directory/files top)))))
