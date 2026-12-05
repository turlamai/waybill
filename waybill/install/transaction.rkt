#lang racket/base
(require racket/file racket/path)
(provide install-file! recover-file-install! uninstall-file!)

;; Reserved sibling paths. Cooperating installers share a persistent lock
;; file; the caller must stop the application and authenticate the source.
;; The parent directory must be trusted and the lock file must not be removed.
;; This protocol handles process interruption, not power-loss durability.
(define (paths target)
  (values (path-add-extension target #".waybill-new" #".")
          (path-add-extension target #".waybill-old" #".")
          (path-add-extension target #".waybill-pending" #".")))

(define (marker-temp target)
  (path-add-extension target #".waybill-journal" #"."))

;; A separate commit marker distinguishes an intentional removal from a
;; lost installed file. Never infer permission to delete the only backup.
(define (removed-marker target)
  (path-add-extension target #".waybill-removed" #"."))

(define (lock-path target)
  (path-add-extension target #".waybill-lock" #"."))

;; Do not unlink the lock file: a waiter might still hold the old inode.
;; OS advisory locks are released when the port/process closes.
(define (with-install-lock target thunk)
  (define lock (lock-path target))
  (make-parent-directory* target)
  (check-paths! lock)
  (call-with-output-file lock
    #:exists 'append
    (lambda (port)
      (unless (port-try-file-lock? port 'exclusive)
        (error 'file-install "installation is locked by another operation"))
      (dynamic-wind
        void thunk
        (lambda () (port-file-unlock port))))))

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
  (define target (simplify-path (path->complete-path destination)))
  (with-install-lock target (lambda () (recover/locked! target))))

(define (recover/locked! target)
  (define-values (staged backup pending) (paths target))
  (define journal (marker-temp target))
  (define removed (removed-marker target))
  (check-paths! target staged backup pending journal removed)
  (cond
    [(regular? removed)
     (unless (and (equal? (file->string removed) "remove")
                  (not (ormap present? (list target staged pending journal))))
       (error 'recover-file-install! "invalid committed removal state"))
     (remove-file! backup)
     (remove-file! removed)
     'removed]
    [(regular? pending)
     (define mode (file->string pending))
     (cond
       [(equal? mode "replace")
        (cond [(regular? backup) (rename-file-or-directory backup target #t)]
              [(not (regular? target))
               (error 'recover-file-install! "previous installation is missing")])]
       [(equal? mode "remove")
        (when (or (present? staged) (present? journal)
                  (equal? (regular? target) (regular? backup)))
          (error 'recover-file-install! "invalid pending removal state"))
        (when (regular? backup)
          (rename-file-or-directory backup target))]
       [(equal? mode "fresh")
        (when (regular? backup)
          (error 'recover-file-install! "unexpected backup for fresh installation"))
        (remove-file! target)]
       [else (error 'recover-file-install! "invalid transaction marker")])
     (remove-file! staged)
     (remove-file! journal)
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
     (remove-file! journal)
     'clean]))

(define (install-file! source destination
                       #:check [check (lambda (_) #t)]
                       #:health-check [health-check (lambda (_) #t)])
  (define input (simplify-path (path->complete-path source)))
  (define target (simplify-path (path->complete-path destination)))
  (when (or (equal? input (lock-path target))
            (and (regular? input) (regular? (lock-path target))
                 (equal? (file-or-directory-identity input)
                         (file-or-directory-identity (lock-path target)))))
    (error 'install-file! "source must not alias lock file"))
  (with-install-lock target (lambda () (install/locked! input target check health-check)))
  destination)

(define (install/locked! input target check health-check)
  (define-values (staged backup pending) (paths target))
  (define journal (marker-temp target))
  (define removed (removed-marker target))
  (unless (regular? input)
    (raise-argument-error 'install-file! "existing regular source file" input))
  (when (for/or ([p (in-list (list target staged backup pending journal removed))])
          (or (equal? input p)
              (and (regular? p)
                   (equal? (file-or-directory-identity input)
                           (file-or-directory-identity p)))))
    (error 'install-file! "source must not alias transaction paths"))
  (make-parent-directory* target)
  (check-paths! target staged backup pending journal removed)
  (when (ormap present? (list staged backup pending journal removed))
    (error 'install-file! "unfinished transaction; recover before installation"))
  (with-handlers ([(lambda (_) #t)
                   (lambda (failure)
                     (parameterize-break #f (recover/locked! target))
                     (raise failure))])
    (copy-file input staged)
    (unless (eq? #t (check staged))
      (error 'install-file! "staged file rejected"))
    ;; Publish a complete marker by same-directory rename. A process killed
    ;; while writing the journal leaves no pending marker and no moved target.
    (parameterize-break #f
      (display-to-file (if (regular? target) "replace" "fresh") journal)
      (rename-file-or-directory journal pending))
    (when (regular? target) (rename-file-or-directory target backup))
    (rename-file-or-directory staged target)
    ;; Keep the rollback state until the installed version passes its check.
    ;; The callback must not leave the target running or locked on failure.
    (unless (eq? #t (health-check target))
      (error 'install-file! "installed file failed health check"))
    ;; Removing the marker is the commit point; backup cleanup is postcommit.
    (parameterize-break #f (delete-file pending)))
  (remove-file! backup)
  target)

;; Only caller-owned, unmanaged single-file installations are supported.
;; Native package managers retain ownership of their uninstall workflows.
;; Caller stops the application and supplies a trusted parent directory.
(define (uninstall-file! destination #:check [check (lambda (_) #t)])
  (define target (simplify-path (path->complete-path destination)))
  (with-install-lock target
    (lambda ()
      (define-values (staged backup pending) (paths target))
      (define journal (marker-temp target))
      (define removed (removed-marker target))
      (check-paths! target staged backup pending journal removed)
      (when (ormap present? (list staged backup pending journal removed))
        (error 'uninstall-file! "unfinished transaction; recover before removal"))
      (cond
        [(not (regular? target)) 'absent]
        [else
         (unless (eq? #t (check target))
           (error 'uninstall-file! "installed file rejected for removal"))
         (with-handlers ([(lambda (_) #t)
                          (lambda (failure)
                            (parameterize-break #f (recover/locked! target))
                            (raise failure))])
           (parameterize-break #f
             (display-to-file "remove" journal)
             (rename-file-or-directory journal pending))
           (rename-file-or-directory target backup)
           ;; Commit by renaming the intent marker, before deleting the backup.
           (parameterize-break #f (rename-file-or-directory pending removed)))
         ;; Postcommit cleanup can be retried using recover-file-install!.
         (remove-file! backup)
         (remove-file! removed)
         'removed]))))
