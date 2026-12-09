#lang racket/base
(require racket/match waybill
         waybill/install/transaction
         waybill/install/directory waybill/install/tree-integrity
         waybill/install/journaled-update
         "install-probe.rkt"
         (only-in waybill/install/private/coordination
                  normal present? regular? transaction-paths temp-path
                  with-lifecycle-lock call-with-nested-install))
(provide lifecycle-command-specs dispatch-lifecycle-command)

(define lifecycle-command-specs
  (list
   (hasheq 'name "install-file"
           'arguments '("SOURCE" "DESTINATION" "SIZE" "SHA256" "quiescent")
           'argument_alternatives '(("absent") ("OLD_SIZE" "OLD_SHA256"))
           'optional_probe_arguments probe-arguments 'probe_maximum_timeout_seconds 300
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
           'authenticated_metadata_required #t)
   (hasheq 'name "install-directory"
           'arguments '("SOURCE" "DESTINATION" "SHA256" "MAX_BYTES" "quiescent")
           'argument_alternatives '(("absent") ("OLD_SHA256" "OLD_MAX_BYTES"))
           'optional_probe_arguments probe-arguments 'probe_maximum_timeout_seconds 300
           'profile tree-integrity-profile 'consumes_source #t
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)
   (hasheq 'name "uninstall-directory"
           'arguments '("DESTINATION" "SHA256" "MAX_BYTES" "quiescent")
           'profile tree-integrity-profile
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)
   (hasheq 'name "recover-directory"
           'arguments '("DESTINATION" "quiescent")
           'argument_alternatives '(("absent") ("SHA256" "MAX_BYTES"))
           'profile tree-integrity-profile
           'mutates_files #t 'unmanaged_only #t 'quiescence_required #t
           'authenticated_metadata_required #t)))

(define (verified size digest)
  (lambda (p)
    (verify-artifact! p size digest)
    #t))

(define (reject-opposite! target [kind 'file])
  (when (ormap present? (transaction-paths target (if (eq? kind 'file) 'directory 'file)))
    (error 'installation "conflicting opposite-kind transaction")))

(define (directory? p)
  (and (directory-exists? p) (not (link-exists? p))))

(define (verified-tree digest maximum)
  (lambda (p)
    (verify-directory-tree! p digest #:maximum-bytes maximum)
    #t))

(define (install-tree source destination digest maximum previous [probe #f])
  (define input (normal source))
  (define target (normal destination))
  (define check (verified-tree digest maximum))
  (with-lifecycle-lock target
    (lambda ()
      (reject-opposite! target 'directory)
      (cond
        [previous
         (unless (directory? target)
           (error 'install-directory "expected previous regular directory"))
         (previous target)]
        [(present? target)
         (error 'install-directory "fresh installation requires absent destination")])
      (when probe (check-probe! probe))
      (call-with-nested-install target
        (lambda ()
          (install-directory! input target #:check check
                              #:health-check (checked-install-health check probe)))))
    #:source input)
  (hasheq 'command "install-directory" 'installed #t 'profile tree-integrity-profile
          'health_probe_passed (if probe #t 'null)))

(define (uninstall-tree destination digest maximum)
  (define target (normal destination))
  (define outcome
    (with-lifecycle-lock target
      (lambda ()
        (reject-opposite! target 'directory)
        (call-with-nested-install target
          (lambda ()
            (uninstall-directory! target #:check (verified-tree digest maximum)))))))
  (hasheq 'command "uninstall-directory" 'outcome (symbol->string outcome)))

(define (install source destination size digest previous [probe #f])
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
      (when probe (check-probe! probe))
      (call-with-nested-install target
        (lambda ()
          (install-file! input target #:check check
                         #:health-check (checked-install-health check probe)))))
    #:source input)
  (hasheq 'command "install-file" 'installed #t 'size size
          'health_probe_passed (if probe #t 'null)))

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

;; Predict only the survivor of a valid raw installation transaction. Refuse an
;; inconsistent state before calling the mutating recovery primitive.
;; Hold the same lifecycle lock throughout; a journaled update is rejected
;; by the lock wrapper, so product reconciliation cannot be bypassed.
(define (recovery-survivor target kind valid?)
  (define ps (transaction-paths target kind))
  (define staged (list-ref ps 0))
  (define backup (list-ref ps 1))
  (define pending (list-ref ps 2))
  (define journal (list-ref ps 3))
  (define removed (list-ref ps 4))
  (for ([p (in-list (list target staged backup))])
    (when (and (present? p) (not (valid? p)))
      (error 'recover-installation "unexpected installation path kind")))
  (for ([p (in-list (list pending journal removed))])
    (when (and (present? p) (not (regular? p)))
      (error 'recover-installation "unexpected transaction marker kind")))
  (define (marker path)
    (call-with-input-file path (lambda (in) (read-bytes 8 in)) #:mode 'binary))
  (cond
    [(regular? removed)
     (unless (and (equal? (marker removed) #"remove")
                  (not (ormap present? (list target staged pending journal))))
       (error 'recover-installation "invalid committed removal state"))
     #f]
    [(regular? pending)
     (define mode (marker pending))
     (cond
       [(equal? mode #"replace")
        (cond [(valid? backup) backup]
              [(valid? target) target]
              [else (error 'recover-installation "missing previous installation")])]
       [(equal? mode #"remove")
        (when (or (present? staged) (present? journal)
                  (equal? (valid? target) (valid? backup)))
          (error 'recover-installation "invalid pending removal state"))
        (if (valid? backup) backup target)]
       [(equal? mode #"fresh")
        (when (present? backup)
          (error 'recover-installation "unexpected backup for fresh installation"))
        #f]
       [else (error 'recover-installation "invalid transaction marker")])]
    [else
     (when (and (valid? backup) (not (valid? target)))
       (error 'recover-installation "backup exists without installed file"))
     (and (valid? target) target)]))

(define (confirm-survivor survivor valid? check)
  (cond
    [check
     (unless (and survivor (valid? survivor))
       (error 'recover-installation "expected surviving installation of requested kind"))
     (check survivor)]
    [survivor (error 'recover-installation "expected absent installation")]))

(define (recover-kind destination kind check)
  (define target (normal destination))
  (define valid? (if (eq? kind 'file) regular? directory?))
  (define recover! (if (eq? kind 'file) recover-file-install! recover-directory-install!))
  (define outcome
    (with-lifecycle-lock target
      (lambda ()
        (reject-opposite! target kind)
        (confirm-survivor (recovery-survivor target kind valid?) valid? check)
        (define result
          (call-with-nested-install target (lambda () (recover! target))))
        (confirm-survivor (and (present? target) target) valid? check)
        result)))
  (hasheq 'command (if (eq? kind 'file) "recover-file" "recover-directory")
          'outcome (symbol->string outcome)
          'survivor_verified (and check #t)))

(define (recover destination expected)
  (recover-kind destination 'file
                (and expected (verified (car expected) (cdr expected)))))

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
  (define (probe executable size digest timeout arguments)
    (make-checked-probe executable (size-value size) (digest-value digest)
                        (size-value timeout) arguments invalid))
  (match args
    [(list "install-file" source destination size digest "quiescent" "absent"
           "--probe" exe probe-size probe-digest timeout arguments ...)
     (install source destination (size-value size) (digest-value digest) #f
              (probe exe probe-size probe-digest timeout arguments))]
    [(list "install-file" source destination size digest "quiescent" old-size old-digest
           "--probe" exe probe-size probe-digest timeout arguments ...)
     (install source destination (size-value size) (digest-value digest)
              (cons (size-value old-size) (digest-value old-digest))
              (probe exe probe-size probe-digest timeout arguments))]
    [(list "install-directory" source destination digest maximum "quiescent" "absent"
           "--probe" exe probe-size probe-digest timeout arguments ...)
     (install-tree source destination (digest-value digest) (size-value maximum) #f
                   (probe exe probe-size probe-digest timeout arguments))]
    [(list "install-directory" source destination digest maximum "quiescent" old-digest old-maximum
           "--probe" exe probe-size probe-digest timeout arguments ...)
     (install-tree source destination (digest-value digest) (size-value maximum)
                   (verified-tree (digest-value old-digest) (size-value old-maximum))
                   (probe exe probe-size probe-digest timeout arguments))]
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
    [(list "install-directory" source destination digest maximum "quiescent" "absent")
     (install-tree source destination (digest-value digest) (size-value maximum) #f)]
    [(list "install-directory" source destination digest maximum "quiescent" old-digest old-maximum)
     (install-tree source destination (digest-value digest) (size-value maximum)
                   (verified-tree (digest-value old-digest) (size-value old-maximum)))]
    [(list "uninstall-directory" destination digest maximum "quiescent")
     (uninstall-tree destination (digest-value digest) (size-value maximum))]
    [(list "recover-directory" destination "quiescent" "absent")
     (recover-kind destination 'directory #f)]
    [(list "recover-directory" destination "quiescent" digest maximum)
     (recover-kind destination 'directory
                   (verified-tree (digest-value digest) (size-value maximum)))]
    [_ #f]))
