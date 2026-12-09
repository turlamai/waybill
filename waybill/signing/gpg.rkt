#lang racket/base
(require racket/file racket/path racket/port racket/system racket/string)
(provide gpg-detach-sign!)

;; Credentials remain caller-owned. Passphrases never become command-line
;; arguments, environment variables or diagnostic messages.
(define (gpg-detach-sign! artifact destination
                          #:key key #:homedir [homedir #f]
                          #:passphrase [passphrase #f]
                          #:gpg [gpg (find-executable-path "gpg")]
                          #:run [run system*])
  (unless (and (file-exists? artifact) (not (link-exists? artifact)))
    (raise-argument-error 'gpg-detach-sign! "existing regular artifact" artifact))
  (unless (and (string? key) (not (string=? key "")))
    (raise-argument-error 'gpg-detach-sign! "nonempty key identifier" key))
  (when (and passphrase
             (not (and (string? passphrase)
                       (not (regexp-match? #rx"[\r\n\u0000]" passphrase)))))
    (error 'gpg-detach-sign! "passphrase must be a single line"))
  ;; A supplied keyring must already be provisioned. Do not let a
  ;; misspelled path create a new credential environment or stage output.
  (define home
    (and homedir
         (begin
           (unless (and (path-string? homedir) (directory-exists? homedir))
             (raise-argument-error 'gpg-detach-sign! "existing keyring directory or #f" homedir))
           (path->complete-path homedir))))
  (unless gpg (error 'gpg-detach-sign! "gpg was not found"))
  (define source (simplify-path (path->complete-path artifact)))
  (define target (simplify-path (path->complete-path destination)))
  (when (or (equal? source target)
            (and (file-exists? target)
                 (equal? (file-or-directory-identity source)
                         (file-or-directory-identity target))))
    (error 'gpg-detach-sign! "signature destination must differ from artifact"))
  (make-parent-directory* target)
  (define staging #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! staging (make-temporary-file "waybill-gpg-~a" 'directory (path-only target))))
      (define output (build-path staging "signature.asc"))
      (define args
        (append (list "--batch" "--yes" "--armor" "--detach-sign")
                (if home (list "--homedir" (path->string home)) '())
                (if passphrase (list "--pinentry-mode" "loopback" "--passphrase-fd" "0") '())
                (list "--local-user" key "--output" (path->string output)
                      "--" (path->string source))))
      (define ok?
        (with-handlers ([exn:fail? (lambda (_) #f)])
          (parameterize ([current-input-port (open-input-string
                                             (if passphrase (string-append passphrase "\n") ""))]
                         [current-output-port (open-output-nowhere)]
                         [current-error-port (open-output-nowhere)])
            (apply run gpg args))))
      (unless (and ok? (file-exists? output) (not (link-exists? output))
                   (positive? (file-size output)))
        (error 'gpg-detach-sign! "GPG signing failed; sensitive diagnostics omitted"))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and staging (directory-exists? staging))
          (delete-directory/files staging))))))
