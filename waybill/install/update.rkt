#lang racket/base
(require racket/path
         waybill/install/transaction
         waybill/install/directory
         "private/coordination.rkt")
(module+ internal (provide apply-update!))
(provide apply-file-update! apply-directory-update!
         (struct-out exn:fail:update))

;; The phase records where orchestration failed, not whether a filesystem
;; transaction committed. An install error may include postcommit cleanup.
(struct exn:fail:update exn:fail (phase cause) #:transparent)

(define (phase-error phase message cause)
  (raise (exn:fail:update
          (format "waybill update (~a): ~a" phase message)
          (current-continuation-marks) phase cause)))

(define (in-phase phase thunk)
  (with-handlers ([exn:fail?
                   (lambda (failure)
                     (phase-error phase (exn-message failure) failure))])
    (thunk)))

(define (require-approval phase callback target)
  (unless (eq? #t (in-phase phase (lambda () (callback target))))
    (phase-error phase "callback did not approve" #f)))

(define (apply-update! who installer source destination stop restart check health-check)
  ;; Validate callback contracts before touching application lifecycle.
  (for ([callback (in-list (list stop restart check health-check))])
    (unless (and (procedure? callback) (procedure-arity-includes? callback 1))
      (raise-argument-error who "procedure accepting one path argument" callback)))
  (define input (simplify-path (path->complete-path source)))
  (define target (normal destination))
  ;; Application-specific shutdown and restart are injected, never inferred
  ;; from a process name or a PID. The public wrappers hold the shared lock.
  (require-approval 'stop stop target)
  (in-phase 'install
            (lambda ()
              (call-with-nested-install target
                (lambda ()
                  (installer input target #:check check #:health-check health-check)))))
  ;; Installation returned successfully: the filesystem has committed.
  ;; A subsequent restart failure must not be reported as a rollback.
  (require-approval 'restart restart target)
  destination)

(define (apply-file-update! source destination
                            #:stop stop #:restart restart
                            #:check check #:health-check health-check)
  (with-lifecycle-lock destination
    (lambda ()
      (apply-update! 'apply-file-update! install-file! source destination
                     stop restart check health-check))
    #:source (normal source)))

(define (apply-directory-update! source destination
                                 #:stop stop #:restart restart
                                 #:check check #:health-check health-check)
  (with-lifecycle-lock destination
    (lambda ()
      (apply-update! 'apply-directory-update! install-directory! source destination
                     stop restart check health-check))
    #:source (normal source)))
