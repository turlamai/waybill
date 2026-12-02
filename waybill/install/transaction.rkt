#lang racket/base
(require racket/file racket/path)
(provide install-file! recover-file-install!)

;; Reserved sibling paths. The caller must hold exclusive access to the
;; target and these paths, stop the application and authenticate the source.
;; This protocol handles process interruption, not power-loss durability.
(define (paths target)
  (values (path-add-extension target #".waybill-new" #".")
          (path-add-extension target #".waybill-old" #".")
          (path-add-extension target #".waybill-pending" #".")))

(define (present? p)
  (or (file-exists? p) (directory-exists? p) (link-exists? p)))

(define (regular? p)
  (and (file-exists? p) (not (link-exists? p))))

(define (check-paths! . ps)
  (for ([p (in-list ps)])
    (when (and (present? p) (not (regular? p)))
      (error 'file-install "unexpected non-regular transaction path: ~a" p))))

(define (remove-file! p)
  (when (regular? p) (delete-file p)))

;; Pending marker means commit has not been acknowledged. Restore the
;; previous installed file if present, or remove a new first installation.
(define (recover-file-install! destination)
  (define target (path->complete-path destination))
  (define-values (staged backup pending) (paths target))
  (check-paths! target staged backup pending)
  (cond
    [(regular? pending)
     (define mode (file->string pending))
     (cond
       [(equal? mode "replace")
        (cond [(regular? backup) (rename-file-or-directory backup target #t)]
              [(not (regular? target))
               (error 'recover-file-install! "previous installation is missing")])]
       [(equal? mode "fresh")
        (when (regular? backup)
          (error 'recover-file-install! "unexpected backup for fresh installation"))
        (remove-file! target)]
       [else (error 'recover-file-install! "invalid transaction marker")])
     (remove-file! staged)
     (remove-file! pending)
     'rolled-back]
    [else
     ;; No pending marker: a successful transaction may have left a backup
     ;; after commit. Never discard the only surviving copy.
     (when (regular? backup)
       (unless (regular? target)
         (error 'recover-file-install! "backup exists without installed file"))
       (remove-file! backup))
     (remove-file! staged)
     'clean]))

(define (install-file! source destination #:check [check (lambda (_) #t)])
  (define input (simplify-path (path->complete-path source)))
  (define target (simplify-path (path->complete-path destination)))
  (define-values (staged backup pending) (paths target))
  (unless (regular? input)
    (raise-argument-error 'install-file! "existing regular source file" source))
  (when (for/or ([p (in-list (list target staged backup pending))])
          (or (equal? input p)
              (and (regular? p)
                   (equal? (file-or-directory-identity input)
                           (file-or-directory-identity p)))))
    (error 'install-file! "source must not alias transaction paths"))
  (make-parent-directory* target)
  (check-paths! target staged backup pending)
  (when (or (present? staged) (present? backup) (present? pending))
    (error 'install-file! "unfinished transaction; recover before installation"))
  (with-handlers ([(lambda (_) #t)
                   (lambda (failure)
                     (parameterize-break #f (recover-file-install! target))
                     (raise failure))])
    (copy-file input staged)
    (unless (eq? #t (check staged))
      (error 'install-file! "staged file rejected"))
    ;; The marker is written before moving the installed file. A break
    ;; during this short sequence is deferred until marker creation ends.
    (parameterize-break #f
      (display-to-file (if (regular? target) "replace" "fresh") pending))
    (when (regular? target) (rename-file-or-directory target backup))
    (rename-file-or-directory staged target)
    ;; Removing the marker is the commit point; backup cleanup is postcommit.
    (parameterize-break #f (delete-file pending)))
  (remove-file! backup)
  destination)
