#lang racket/base
(require racket/file racket/path racket/system)
(provide build-nsis!)

;; Trusted caller scripts must use the WAYBILL_OUTPUT preprocessor definition
;; for OutFile. The caller owns installer identity, UI, payload and signing.
(define (build-nsis! script destination
                     #:makensis [tool (find-executable-path "makensis")]
                     #:run [run system*])
  (define input (path->complete-path script))
  (define target (path->complete-path destination))
  (unless (file-exists? input)
    (raise-argument-error 'build-nsis! "existing NSIS script" script))
  (unless tool (error 'build-nsis! "makensis was not found"))
  (when (or (equal? (simplify-path input) (simplify-path target))
            (and (file-exists? target)
                 (equal? (file-or-directory-identity input)
                         (file-or-directory-identity target))))
    (error 'build-nsis! "output must not alias script"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-nsis-~a" 'directory (path-only target))))
      (define out (build-path scratch "package.exe"))
      (define define-option
        (string-append (if (eq? (system-type 'os) 'windows) "/D" "-D")
                       "WAYBILL_OUTPUT=" (path->string out)))
      (unless (parameterize ([current-directory (path-only input)])
                (run tool define-option (path->string input)))
        (error 'build-nsis! "makensis failed"))
      (unless (and (file-exists? out) (not (link-exists? out))
                   (positive? (file-size out)))
        (error 'build-nsis! "expected nonempty installer using WAYBILL_OUTPUT"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (when (and scratch (directory-exists? scratch))
        (delete-directory/files scratch)))))
