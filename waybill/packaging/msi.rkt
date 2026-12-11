#lang racket/base
(require racket/file racket/path racket/system racket/port)
(provide build-msi! ensure-wix-extensions!)

(define default-extensions '("WixToolset.UI.wixext" "WixToolset.Util.wixext"))

;; Extension installation is explicit because it modifies the WiX cache and
;; may access the network. Callers can pre-provision extensions in offline CI.
(define (ensure-wix-extensions! wix
                                #:extensions [extensions default-extensions]
                                #:run [run system*])
  (define version-output
    (with-output-to-string
      (lambda ()
        (unless (run wix "--version")
          (error 'ensure-wix-extensions! "could not determine WiX version")))))
  (define match (regexp-match #px"^[0-9]+[.][0-9]+[.][0-9]+" version-output))
  (unless match (error 'ensure-wix-extensions! "unrecognized WiX version"))
  (for ([extension (in-list extensions)])
    (unless (run wix "extension" "add" "-g"
                 (string-append extension "/" (car match)))
      (error 'ensure-wix-extensions! "could not install WiX extension: ~a" extension))))

;; The prepared source retains its original location for relative references.
;; Callers own installer identity, source templates, assets and signing.
(define (build-msi! source destination
                    #:architecture architecture
                    #:extensions [extensions default-extensions]
                    #:wix [wix (or (find-executable-path "wix")
                                   (find-executable-path "wix.exe"))]
                    #:run [run system*])
  (unless (member architecture '("x64" "arm64" "x86"))
    (raise-argument-error 'build-msi! "WiX architecture string" architecture))
  (unless (file-exists? source)
    (raise-argument-error 'build-msi! "existing WiX source file" source))
  (unless wix (error 'build-msi! "WiX Toolset was not found"))
  (define input (path->complete-path source))
  (define target (path->complete-path destination))
  ;; Match the NSIS and signing builders: never publish output over the
  ;; caller's input, including a lexical alias or an existing file alias.
  (when (or (equal? (simplify-path input) (simplify-path target))
            (and (file-exists? target)
                 (equal? (file-or-directory-identity input)
                         (file-or-directory-identity target))))
    (error 'build-msi! "output must not alias WiX source"))
  (make-parent-directory* target)
  (define staging #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! staging (make-temporary-file "waybill-msi-~a" 'directory (path-only target))))
      (define output (build-path staging "package.msi"))
      (define args
        (append (list "build" "-arch" architecture)
                (apply append (for/list ([extension (in-list extensions)])
                                (list "-ext" extension)))
                (list "-o" (path->string output) (path->string input))))
      (unless (apply run wix args)
        (error 'build-msi! "WiX build failed"))
      (unless (and (file-exists? output) (not (link-exists? output))
                   (positive? (file-size output)))
        (error 'build-msi! "WiX did not produce a nonempty MSI"))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and staging (directory-exists? staging))
          (delete-directory/files staging))))))
