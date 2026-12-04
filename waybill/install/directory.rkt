#lang racket/base
(require racket/file racket/path)
(provide install-directory! recover-directory-install!)

;; Caller authenticates and prepares a complete sibling directory on the
;; destination filesystem. No recursive copy: rename preserves bundle metadata,
;; symlinks and permissions. Caller stops the app and owns trusted parent.
;; Process interruption recovery only, not power-loss durability.
(define (suffix p s) (path-add-extension p s #"."))
(define (present? p)
  (or (file-exists? p) (directory-exists? p) (link-exists? p)))
(define (dir? p) (and (directory-exists? p) (not (link-exists? p))))
(define (regular? p) (and (file-exists? p) (not (link-exists? p))))
(define (check-kind p pred)
  (when (and (present? p) (not (pred p)))
    (error 'directory-install "unexpected transaction path: ~a" p)))
(define (remove-dir! p)
  (when (dir? p) (delete-directory/files p)))
(define (remove-file! p)
  (when (regular? p) (delete-file p)))
(define (paths target)
  (values (suffix target #".waybill-dir-new")
          (suffix target #".waybill-dir-old")
          (suffix target #".waybill-dir-pending")
          (suffix target #".waybill-dir-journal")))
(define (with-lock target thunk)
  (define lock (suffix target #".waybill-lock"))
  (make-parent-directory* target)
  (check-kind lock regular?)
  (call-with-output-file lock #:exists 'append
    (lambda (port)
      (unless (port-try-file-lock? port 'exclusive)
        (error 'directory-install "installation is locked"))
      (dynamic-wind void thunk (lambda () (port-file-unlock port))))))
(define (check-paths target staged backup pending journal)
  (for ([p (list target staged backup)]) (check-kind p dir?))
  (for ([p (list pending journal)]) (check-kind p regular?)))
(define (recover/locked! target)
  (define-values (staged backup pending journal) (paths target))
  (check-paths target staged backup pending journal)
  (cond
    [(regular? pending)
     (define mode (file->string pending))
     (cond
       [(equal? mode "replace")
        (cond
          [(dir? backup)
           ;; Delete the failed new installation before restoring old.
           ;; If interrupted, backup and marker remain for another recovery.
           (remove-dir! target)
           (rename-file-or-directory backup target)]
          [(not (dir? target))
           (error 'directory-install "previous installation missing")])]
       [(equal? mode "fresh")
        (when (present? backup)
          (error 'directory-install "unexpected backup for fresh install"))
        (remove-dir! target)]
       [else (error 'directory-install "invalid pending marker")])
     (remove-dir! staged)
     (remove-file! journal)
     (remove-file! pending)
     'rolled-back]
    [else
     (when (present? backup)
       (unless (dir? target)
         (error 'directory-install "backup exists without installed directory"))
       (remove-dir! backup))
     (remove-dir! staged)
     (remove-file! journal)
     'clean]))
(define (normal p)
  (simplify-path (path->complete-path p)))
(define (recover-directory-install! destination)
  (define target (normal destination))
  (with-lock target (lambda () (recover/locked! target))))
(define (install-directory! source destination
                            #:check [check (lambda (_) #t)]
                            #:health-check [health-check (lambda (_) #t)])
  (define input (normal source))
  (define target (normal destination))
  (define-values (staged backup pending journal) (paths target))
  (unless (and (dir? input)
               (equal? (path-only input) (path-only target)))
    (error 'install-directory! "source must be a prepared sibling directory"))
  (with-lock target
    (lambda ()
      (check-paths target staged backup pending journal)
      ;; Different path spellings can refer to the same directory on
      ;; case-insensitive filesystems. Reject aliases before moving anything.
      (when (for/or ([p (in-list (list target staged backup pending journal))])
              (or (equal? input p)
                  (and (dir? p)
                       (equal? (file-or-directory-identity input)
                               (file-or-directory-identity p)))))
        (error 'install-directory! "source aliases transaction path"))
      (when (ormap present? (list staged backup pending journal))
        (error 'install-directory! "unfinished transaction; recover first"))
      (unless (eq? #t (check input))
        (error 'install-directory! "prepared directory rejected"))
      ;; Ownership transfers at the first rename. A failed installation
      ;; consumes the prepared input; caller must stage a new one to retry.
      (with-handlers ([(lambda (_) #t)
                       (lambda (failure)
                         (parameterize-break #f (recover/locked! target))
                         (raise failure))])
        (rename-file-or-directory input staged)
        (parameterize-break #f
          (display-to-file (if (dir? target) "replace" "fresh") journal)
          (rename-file-or-directory journal pending))
        (when (dir? target) (rename-file-or-directory target backup))
        (rename-file-or-directory staged target)
        (unless (eq? #t (health-check target))
          (error 'install-directory! "installed directory failed health check"))
        (parameterize-break #f (delete-file pending)))
      (remove-dir! backup)))
  destination)
