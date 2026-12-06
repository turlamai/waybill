#lang racket/base
(require racket/file racket/path
         waybill/install/update
         (submod waybill/install/update internal)
         waybill/install/transaction
         waybill/install/directory
         "private/coordination.rkt")
(provide apply-journaled-file-update! apply-journaled-directory-update!
         pending-update-phase recover-journaled-update!)

;; All cooperating Waybill installation operations share the same lock.
;; The caller owns a trusted parent and coordinates external installers.
;; The log is an intent, not proof of a side effect.
;; Fixed bounded records avoid reading arbitrary serialized Racket objects.
(struct intent (kind phase recovery) #:transparent)
(define recovery-results '(clean rolled-back removed))
(define (encode kind phase [recovery #f])
  (string->bytes/utf-8
   (if recovery
       (format "waybill-update-v1 ~a ~a recovered ~a\n" kind phase recovery)
       (format "waybill-update-v1 ~a ~a\n" kind phase))))
(define (read-state target)
  (guard target)
  (define log (log-path target))
  (cond
    [(not (present? log)) #f]
    [else
     (define data (call-with-input-file log (lambda (p) (read-bytes 81 p))))
     (or (for*/or ([kind (in-list '(file directory))]

                   [phase (in-list '(stop install restart done))]
                   [result (in-list (if (eq? phase 'done) '(#f) (cons #f recovery-results)))])
           (and (equal? data (encode kind phase result))
                (intent kind phase result)))
         (error 'journaled-update "invalid lifecycle journal: ~a" log))]))
(define (pending-update-phase destination)
  (define state (read-state (normal destination)))
  (and state (cons (intent-kind state) (intent-phase state))))
(define (discard-temp! target)
  (guard target)
  (when (regular? (temp-path target))
    (delete-file (temp-path target))))
(define (publish! target kind phase [result #f])
  (parameterize-break #f
    (guard target)
    ;; A previous interruption may leave a partial next record; the
    ;; published record remains authoritative.
    (discard-temp! target)
    (call-with-output-file (temp-path target)
      (lambda (p) (write-bytes (encode kind phase result) p) (void)))
    (rename-file-or-directory (temp-path target) (log-path target) #t)))
(define (clear! target)
  (parameterize-break #f
    (discard-temp! target)
    (when (regular? (log-path target)) (delete-file (log-path target)))))
(define (callback! who p n)
  (unless (and (procedure? p) (procedure-arity-includes? p n))
    (raise-argument-error who (format "procedure accepting ~a arguments" n) p)))
;; Only a new, clean installation may own a newly published lifecycle.
;; The installer repeats its own checks under the same lock after stop.
(define (require-clean! who paths)
  (when (ormap present? paths)
    (error who "unfinished or conflicting filesystem transaction; inspect and recover before proceeding")))
(define (directory-installation? p)
  (and (directory-exists? p) (not (link-exists? p))))
(define (preflight! who kind input target)
  (require-clean! who (transaction-paths target))
  (define valid? (if (eq? kind 'file) regular? directory-installation?))
  (unless (valid? input)
    (error who "source must be an existing installation of the requested kind"))
  (when (and (present? target) (not (valid? target)))
    (error who "destination has the wrong installation kind"))
  (when (aliases? input target)
    (error who "source must not alias destination"))
  (when (and (eq? kind 'directory)
             (not (equal? (path-only input) (path-only target))))
    (error who "source must be a prepared sibling directory")))
;; The lifecycle never owns a removal or an opposite-kind transaction.
;; Outside install, the underlying installer has not started or has
;; already returned. Do not recover arbitrary conflicting raw markers.
(define (check-recovery-state! target state)
  (define who 'recover-journaled-update!)
  (define kind (intent-kind state))
  (define phase (intent-phase state))
  (cond
    [(and (eq? phase 'install) (not (intent-recovery state)))
     (require-clean! who (transaction-paths target (if (eq? kind 'file) 'directory 'file)))
     (define pending (path-add-extension target
                       (if (eq? kind 'file) #".waybill-pending" #".waybill-dir-pending") #"."))
     (define removed (path-add-extension target
                       (if (eq? kind 'file) #".waybill-removed" #".waybill-dir-removed") #"."))
     (when (or (present? removed)
               (and (present? pending)
                    (or (not (regular? pending))
                        (not (member (call-with-input-file pending (lambda (p) (read-bytes 8 p))) '(#"replace" #"fresh"))))))
       (error who "conflicting filesystem transaction; lifecycle cannot recover removal or unknown marker"))]
    [else (require-clean! who (transaction-paths target))]))

(define (apply! who kind updater source destination stop check health restart)
  (for ([p (in-list (list stop check health restart))]) (callback! who p 1))
  (define input (normal source))
  (define target (normal destination))
  (with-lifecycle-lock target
    (lambda ()
      (when (or (read-state target) (present? (temp-path target)))
        (error who "unfinished lifecycle; recover before starting another update"))
      (preflight! who kind input target)
      (publish! target kind 'stop)
      ;; Publish the next phase before its first externally visible side effect.
      (apply-update! who updater input target
               (lambda (p)
                        (define approved (stop p))
                        (when (eq? approved #t)
                          (preflight! who kind input target)
                          (publish! target kind 'install))
                        approved)
               (lambda (p)
                           (publish! target kind 'restart)
                           (define approved (restart p))
                           (when (eq? approved #t) (publish! target kind 'done))
                           approved)
               check health)
      (clear! target)
      destination
      ) #:source input #:allow-pending? #t))
(define (apply-journaled-file-update! source destination
                                     #:stop stop #:check check
                                     #:health-check health #:restart restart)
  (apply! 'apply-journaled-file-update! 'file install-file!
          source destination stop check health restart))
(define (apply-journaled-directory-update! source destination
                                          #:stop stop #:check check
                                          #:health-check health #:restart restart)
  (apply! 'apply-journaled-directory-update! 'directory install-directory!
          source destination stop check health restart))

;; No automatic shutdown or restart replay. The caller must reconcile the
;; running application and authenticate the surviving installation. A false
;; return or exception preserves the journal for a later explicit retry.
(define (recover-journaled-update! destination #:quiesce quiesce #:reconcile reconcile)
  (callback! 'recover-journaled-update! quiesce 2)
  (callback! 'recover-journaled-update! reconcile 3)
  (define target (normal destination))
  (with-lifecycle-lock target
    (lambda ()
      (define state (read-state target))
      (cond
        [(not state)
         (discard-temp! target)
         'clean]
        [(eq? (intent-phase state) 'done)
         (check-recovery-state! target state)
         ;; Restart or reconciliation approved and completion was published.
         (clear! target)
         'completed]
        [else
         (define phase (intent-phase state))
         (check-recovery-state! target state)
         (unless (eq? #t (quiesce target phase))
           (error 'recover-journaled-update! "application not confirmed quiescent"))
         (check-recovery-state! target state)

         ;; Once recovery has been published, do not reinterpret an absent
         ;; filesystem marker as a new 'clean result on reconciliation retry.
         (define result
           (or (intent-recovery state)
               (let ([recovered
                      (if (eq? phase 'install)
                          (call-with-nested-install target
                            (lambda ()
                              (case (intent-kind state)
                                [(file) (recover-file-install! target)]
                                [(directory) (recover-directory-install! target)])))
                          'clean)])
                 (unless (memq recovered '(clean rolled-back))
                   (error 'recover-journaled-update! "unexpected filesystem recovery result"))
                 (publish! target (intent-kind state) phase recovered)
                 recovered)))
         (unless (eq? #t (reconcile target phase result))
           (error 'recover-journaled-update! "surviving installation not reconciled"))

         ;; Publish completion before removing the journal. A retry after
         ;; this boundary performs cleanup without replaying callbacks.
         (publish! target (intent-kind state) 'done)
         (clear! target)
         'reconciled])) #:allow-pending? #t))
