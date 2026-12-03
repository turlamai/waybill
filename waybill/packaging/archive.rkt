#lang racket/base
(require racket/file racket/path racket/system)
(provide build-archive!)

;; Archive layout is explicit: either include the source directory itself
;; or its contents. Preserve symlinks rather than following external trees.
;; Native tar/zip implementations are caller-provisioned.
(define (build-archive! root destination
                        #:format format
                        #:layout [layout 'directory]
                        #:tar [tar (find-executable-path "tar")]
                        #:zip [zip (find-executable-path "zip")]
                        #:run [run system*])
  (unless (memq format '(zip tar.gz tar.xz tar.bz2))
    (raise-argument-error 'build-archive! "supported archive format symbol" format))
  (unless (memq layout '(directory contents))
    (raise-argument-error 'build-archive! "(or/c 'directory 'contents)" layout))
  (define source (simplify-path (path->complete-path root)))
  (define target (simplify-path (path->complete-path destination)))
  (unless (and (directory-exists? source) (not (link-exists? root)))
    (raise-argument-error 'build-archive! "existing source directory" root))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-archive! "output must be outside source directory"))
  (define-values (parent name _) (split-path source))
  (unless (and (path? parent) (path? name))
    (error 'build-archive! "cannot archive a filesystem root"))
  (define tool (if (eq? format 'zip) zip tar))
  (unless tool (error 'build-archive! "required archive executable not found"))
  (make-parent-directory* target)
  (define stage #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! stage (make-temporary-file "waybill-archive-~a" 'directory (path-only target))))
      (define out (build-path stage
                              (case format
                                [(zip) "archive.zip"] [(tar.gz) "archive.tar.gz"]
                                [(tar.xz) "archive.tar.xz"] [(tar.bz2) "archive.tar.bz2"])))
      (define directory (if (eq? layout 'directory) parent source))
      ;; Prefix the name to prevent a filename beginning with "-" from
      ;; being interpreted as a native tool option.
      (define entry (if (eq? layout 'directory)
                        (path->string (build-path 'same name))
                        "."))
      (define args
        (case format
          [(zip) (list "-r" "-y" (path->string out) entry)]
          [else
           (list (case format [(tar.gz) "-czf"] [(tar.xz) "-cJf"] [(tar.bz2) "-cjf"])
                 (path->string out) entry)]))
      (unless (parameterize ([current-directory directory])
                (apply run tool args))
        (error 'build-archive! "archive tool failed"))
      (unless (and (file-exists? out) (not (link-exists? out))
                   (positive? (file-size out)))
        (error 'build-archive! "expected nonempty archive"))
      (rename-file-or-directory out target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and stage (directory-exists? stage))
          (delete-directory/files stage))))))
