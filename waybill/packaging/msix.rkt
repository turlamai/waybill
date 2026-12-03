#lang racket/base
(require racket/file racket/path racket/system racket/string)
(provide build-msix! build-msix-bundle!)

;; MakeAppx validates the caller-owned manifest and package identity.
;; These builders produce unsigned packages; signing and Store submission
;; are separate steps. Never disable MakeAppx semantic validation.
(define (default-tool)
  (or (find-executable-path "MakeAppx.exe")
      (find-executable-path "makeappx")))

(define (build-msix! root destination
                     #:makeappx [tool (default-tool)]
                     #:run [run system*])
  (define source (path->complete-path root))
  (unless (file-exists? (build-path source "AppxManifest.xml"))
    (error 'build-msix! "prepared package requires AppxManifest.xml"))
  (build-native! source destination "pack" "package.msix" tool run))

(define (build-msix-bundle! root destination
                            #:makeappx [tool (default-tool)]
                            #:run [run system*])
  (define source (path->complete-path root))
  (unless (directory-exists? source)
    (raise-argument-error 'build-msix-bundle! "package directory" root))
  (define entries (directory-list source #:build? #t))
  (unless (and (pair? entries)
               (for/and ([entry (in-list entries)])
                 (and (file-exists? entry) (not (link-exists? entry))
                      (regexp-match? #px"(?i:[.](msix|appx)$)" (path->string entry)))))
    (error 'build-msix-bundle! "bundle input must contain only regular MSIX or APPX packages"))
  (build-native! source destination "bundle" "package.msixbundle" tool run))

(define (build-native! source destination command filename tool run)
  (unless tool (error 'build-msix! "MakeAppx executable not found; provision Windows SDK"))
  (define input (simplify-path source))
  (define target (simplify-path (path->complete-path destination)))
  (define relative (find-relative-path input target))
  (unless (and (relative-path? relative) (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-msix! "output must be outside package input directory"))
  (make-parent-directory* target)
  (define stage #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! stage (make-temporary-file "waybill-msix-~a" 'directory (path-only target))))
      (define out (build-path stage filename))
      (define args
        (append (list command "/d" (path->string input) "/p" (path->string out))
                (if (equal? command "pack") (list "/h" "SHA256") '())))
      (unless (apply run tool args)
        (error 'build-msix! "MakeAppx ~a failed" command))
      (unless (and (file-exists? out) (not (link-exists? out)) (positive? (file-size out)))
        (error 'build-msix! "MakeAppx did not produce a nonempty package"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and stage (directory-exists? stage))
          (delete-directory/files stage))))))
