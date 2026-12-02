#lang racket/base
(require racket/file racket/path racket/string racket/system racket/port)
(provide sign-authenticode!)

;; Use an already provisioned certificate store identity. Do not pass a PFX
;; password on the command line. Certificate provisioning is caller-owned.
(define (sign-authenticode! source destination
                            #:certificate-sha1 certificate
                            #:timestamp-url timestamp
                            #:signtool [tool (find-executable-path "signtool.exe")]
                            #:run [run system*])
  (unless (and (string? certificate)
               (regexp-match? #px"^[0-9A-Fa-f]{40}$" certificate))
    (error 'sign-authenticode! "a 40-digit certificate thumbprint is required"))
  (unless (and (string? timestamp)
               (regexp-match? #px"^https?://[^[:space:]]+$" timestamp))
    (error 'sign-authenticode! "timestamp service URL is required"))
  (unless (and (file-exists? source) (not (link-exists? source)))
    (raise-argument-error 'sign-authenticode! "existing regular file" source))
  (unless tool (error 'sign-authenticode! "signtool.exe was not found"))
  (define input (path->complete-path source))
  (define target (path->complete-path destination))
  (make-parent-directory* target)
  (define scratch #f)
  (define (step label . args)
    (unless (with-handlers ([exn:fail? (lambda (_) #f)])
              (parameterize ([current-output-port (open-output-nowhere)]
                             [current-error-port (open-output-nowhere)])
                (apply run tool args)))
      (error 'sign-authenticode! "~a failed; sensitive diagnostics omitted" label)))
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-authenticode-~a" 'directory (path-only target))))
      (define staged (build-path scratch (file-name-from-path input)))
      (copy-file input staged)
      (define file (path->string staged))
      (step "Authenticode signing" "sign" "/fd" "SHA256"
            "/sha1" certificate "/tr" timestamp "/td" "SHA256" file)
      ;; SignTool returns nonzero for warnings as well as verification errors.
      (step "Authenticode verification" "verify" "/pa" "/all" "/tw" file)
      (unless (and (file-exists? staged) (not (link-exists? staged))
                   (positive? (file-size staged)))
        (error 'sign-authenticode! "signed artifact missing or empty"))
      (rename-file-or-directory staged target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and scratch (directory-exists? scratch))
          (delete-directory/files scratch))))))
