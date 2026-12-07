#lang racket/base
(require racket/match waybill
         waybill/install/transaction
         waybill/install/journaled-update
         (only-in waybill/install/private/coordination
                  normal present? regular? transaction-paths temp-path
                  with-lifecycle-lock call-with-nested-install))
(provide lifecycle-command-specs dispatch-lifecycle-command)

(define lifecycle-command-specs
  (list
   (hasheq 'name "install-file"
           'arguments '("SOURCE" "DESTINATION" "SIZE" "SHA256" "quiescent")
           'argument_alternatives '(("absent") ("OLD_SIZE" "OLD_SHA256"))
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)
   (hasheq 'name "uninstall-file"
           'arguments '("DESTINATION" "SIZE" "SHA256" "quiescent")
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)
   (hasheq 'name "update-status"
           'arguments '("DESTINATION") 'mutates_files #f)
   (hasheq 'name "recover-file"
           'arguments '("DESTINATION" "quiescent")
           'argument_alternatives '(("absent") ("SIZE" "SHA256"))
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)))

(define (verified size digest)
  (lambda (p)
    (verify-artifact! p size digest)
    #t))

(define (reject-opposite! target)
  (when (ormap present? (transaction-paths target 'directory))
    (error 'file-transaction "conflicting directory transaction")))

(define (install source destination size digest previous)
  (define input (normal source))
  (define target (normal destination))
  (define check (verified size digest))
  ;; Verify the prior state under the same lock used by the nested installer.
  ;; Never let an absent assertion authorize overwriting an existing file.
  (with-lifecycle-lock target
    (lambda ()
      (reject-opposite! target)
      (cond
        [previous
         (unless (regular? target)
           (error 'install-file "expected previous regular installation"))
         ((verified (car previous) (cdr previous)) target)]
        [(present? target)
         (error 'install-file "fresh installation requires absent destination")])
      (call-with-nested-install target
        (lambda ()
          (install-file! input target #:check check #:health-check check))))
    #:source input)
  (hasheq 'command "install-file" 'installed #t 'size size))

(define (uninstall destination size digest)
  (define target (normal destination))
  (define outcome
    (with-lifecycle-lock target
      (lambda ()
        (reject-opposite! target)
        (call-with-nested-install target
          (lambda ()
            (uninstall-file! target #:check (verified size digest)))))))
  (hasheq 'command "uninstall-file" 'outcome (symbol->string outcome)))

;; Predict only the survivor of a valid raw file transaction. Refuse an
;; inconsistent state before calling the mutating recovery primitive.
;; Hold the same lifecycle lock throughout; a journaled update is rejected
;; by the lock wrapper, so product reconciliation cannot be bypassed.
(define (recovery-survivor target)
  (define ps (transaction-paths target 'file))
  (define staged (list-ref ps 0))
  (define backup (list-ref ps 1))
  (define pending (list-ref ps 2))
  (define journal (list-ref ps 3))
  (define removed (list-ref ps 4))
  (for ([p (in-list (cons target ps))])
    (when (and (present? p) (not (regular? p)))
      (error 'recover-file "unexpected non-regular transaction path")))
  (define (marker path)
    (call-with-input-file path (lambda (in) (read-bytes 8 in)) #:mode 'binary))
  (cond
    [(regular? removed)
     (unless (and (equal? (marker removed) #"remove")
                  (not (ormap present? (list target staged pending journal))))
       (error 'recover-file "invalid committed removal state"))
     #f]
    [(regular? pending)
     (define mode (marker pending))
     (cond
       [(equal? mode #"replace")
        (cond [(regular? backup) backup]
              [(regular? target) target]
              [else (error 'recover-file "missing previous installation")])]
       [(equal? mode #"remove")
        (when (or (present? staged) (present? journal)
                  (equal? (regular? target) (regular? backup)))
          (error 'recover-file "invalid pending removal state"))
        (if (regular? backup) backup target)]
       [(equal? mode #"fresh")
        (when (present? backup)
          (error 'recover-file "unexpected backup for fresh installation"))
        #f]
       [else (error 'recover-file "invalid transaction marker")])]
    [else
     (when (and (regular? backup) (not (regular? target)))
       (error 'recover-file "backup exists without installed file"))
     (and (regular? target) target)]))

(define (confirm-survivor survivor expected)
  (cond
    [expected
     (unless (and survivor (regular? survivor))
       (error 'recover-file "expected surviving regular installation"))
     ((verified (car expected) (cdr expected)) survivor)]
    [survivor (error 'recover-file "expected absent installation")]))

(define (recover destination expected)
  (define target (normal destination))
  (define outcome
    (with-lifecycle-lock target
      (lambda ()
        (reject-opposite! target)
        (confirm-survivor (recovery-survivor target) expected)
        (define result
          (call-with-nested-install target (lambda () (recover-file-install! target))))
        (confirm-survivor (and (present? target) target) expected)
        result)))
  (hasheq 'command "recover-file" 'outcome (symbol->string outcome)
          'survivor_verified (and expected #t)))

(define (status destination)
  (define target (normal destination))
  (define phase (pending-update-phase target))
  (hasheq 'command "update-status"
          'pending_update
          (if phase (hasheq 'kind (symbol->string (car phase))
                            'phase (symbol->string (cdr phase))) 'null)
          'file_transaction_present (ormap present? (transaction-paths target 'file))
          'directory_transaction_present (ormap present? (transaction-paths target 'directory))
          'journal_temp_present (present? (temp-path target))))

(define (dispatch-lifecycle-command args invalid size-value digest-value)
  (match args
    [(list "install-file" source destination size digest "quiescent" "absent")
     (install source destination (size-value size) (digest-value digest) #f)]
    [(list "install-file" source destination size digest "quiescent" old-size old-digest)
     (install source destination (size-value size) (digest-value digest)
              (cons (size-value old-size) (digest-value old-digest)))]
    [(list "uninstall-file" destination size digest "quiescent")
     (uninstall destination (size-value size) (digest-value digest))]
    [(list "update-status" destination) (status destination)]
    [(list "recover-file" destination "quiescent" "absent")
     (recover destination #f)]
    [(list "recover-file" destination "quiescent" size digest)
     (recover destination (cons (size-value size) (digest-value digest)))]
    [_ #f]))
