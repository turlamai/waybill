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
(define (encode kind phase)
  (string->bytes/utf-8 (format "waybill-update-v1 ~a ~a\n" kind phase)))
(define (read-state target)
  (guard target)
  (define log (log-path target))
  (cond
    [(not (present? log)) #f]
    [else
     (define data (call-with-input-file log (lambda (p) (read-bytes 81 p))))
     (or (for*/or ([kind (in-list '(file directory))]
                   [phase (in-list '(stop install restart done))])
           (and (equal? data (encode kind phase)) (cons kind phase)))
         (error 'journaled-update "invalid lifecycle journal: ~a" log))]))
(define (pending-update-phase destination)
  (read-state (normal destination)))
(define (discard-temp! target)
  (guard target)
  (when (regular? (temp-path target))
    (delete-file (temp-path target))))
(define (publish! target kind phase)
  (parameterize-break #f
    (guard target)
    ;; A previous interruption may leave a partial next record; the
    ;; published record remains authoritative.
    (discard-temp! target)
    (call-with-output-file (temp-path target)
      (lambda (p) (write-bytes (encode kind phase) p) (void)))
    (rename-file-or-directory (temp-path target) (log-path target) #t)))
(define (clear! target)
  (parameterize-break #f
    (discard-temp! target)
    (when (regular? (log-path target)) (delete-file (log-path target)))))
(define (callback! who p n)
  (unless (and (procedure? p) (procedure-arity-includes? p n))
    (raise-argument-error who (format "procedure accepting ~a arguments" n) p)))
(define (apply! who kind updater source destination stop check health restart)
  (for ([p (in-list (list stop check health restart))]) (callback! who p 1))
  (define input (normal source))
  (define target (normal destination))
  (with-lifecycle-lock target
    (lambda ()
      (when (read-state target)
        (error who "unfinished lifecycle; recover before starting another update"))
      (publish! target kind 'stop)
      ;; Publish the next phase before its first externally visible side effect.
      (apply-update! who updater input target
               (lambda (p)
                        (define approved (stop p))
                        (when (eq? approved #t) (publish! target kind 'install))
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
        [(eq? (cdr state) 'done)
         ;; Restart approved and completion was published; no callback replay.
         (clear! target)
         'completed]
        [else
         (define phase (cdr state))
         (unless (eq? #t (quiesce target phase))
           (error 'recover-journaled-update! "application not confirmed quiescent"))
         (define result
           (call-with-nested-install target
             (lambda ()
               (case (car state)
                 [(file) (recover-file-install! target)]
                 [(directory) (recover-directory-install! target)]))))
         (unless (eq? #t (reconcile target phase result))
           (error 'recover-journaled-update! "surviving installation not reconciled"))
         (clear! target)
         'reconciled])) #:allow-pending? #t))
