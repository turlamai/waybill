#lang racket/base
(require racket/file racket/path)
(provide normal present? regular? log-path temp-path guard
         transaction-paths aliases?
         with-lifecycle-lock with-install-operation call-with-nested-install)

;; Internal shared coordination. Never unlink the advisory lock.
(define (normal p)
  (define-values (parent name _) (split-path (simplify-path (path->complete-path p))))
  (unless (and (path? parent) (path? name))
    (error 'journaled-update "path must name a non-root installation"))
  (build-path parent name))
(define (present? p)
  (or (file-exists? p) (directory-exists? p) (link-exists? p)))
(define (regular? p) (and (file-exists? p) (not (link-exists? p))))
(define (log-path target)
  (path-add-extension target #".waybill-update" #"."))
(define (temp-path target)
  (path-add-extension target #".waybill-update-next" #"."))
(define (lock-path target)
  (path-add-extension target #".waybill-lock" #"."))
(define (journal-paths target)
  (list (log-path target) (temp-path target) (lock-path target)))
(define (transaction-paths target [kind #f])
  (define file-suffixes '(#".waybill-new" #".waybill-old"
                          #".waybill-pending" #".waybill-journal" #".waybill-removed"))
  (define directory-suffixes '(#".waybill-dir-new" #".waybill-dir-old"
                               #".waybill-dir-pending" #".waybill-dir-journal"
                               #".waybill-dir-removed"))
  (for/list ([suffix (in-list (case kind
                                 [(file) file-suffixes]
                                 [(directory) directory-suffixes]
                                 [else (append file-suffixes directory-suffixes)]))])
    (path-add-extension target suffix #".")))
(define (guard-path p)
  (when (and (present? p) (not (regular? p)))
    (error 'journaled-update "unexpected non-regular journal path: ~a" p)))
(define (aliases? a b)
  (or (equal? a b)
      (and (present? a) (present? b)
           (equal? (file-or-directory-identity a)
                   (file-or-directory-identity b)))))
(define (guard target)
  (define reserved (journal-paths target))
  (for ([p (in-list reserved)]) (guard-path p))
  (for ([p (in-list reserved)])
    (when (or (for/or ([q (in-list (cons target (transaction-paths target)))])
                (aliases? p q))
              (for/or ([q (in-list reserved)] #:unless (equal? p q))
                (aliases? p q)))
      (error 'journaled-update "journal paths must not alias installation or transaction paths"))))

;; The holder is thread-bound. Only the explicit internal installer call
;; receives a nested permit; application callbacks never inherit permission.
(define holder (make-parameter #f))
(define permit (make-parameter #f))
(define (source-check target source)
  (when (and source
             (for/or ([p (in-list (append (journal-paths target) (transaction-paths target)))])
               (aliases? source p)))
    (error 'installation "source aliases transaction path; source must not alias reserved transaction paths")))
(define (with-lifecycle-lock destination thunk #:source [source #f]
                             #:allow-pending? [allow-pending? #f])
  (define target (normal destination))
  (guard target)
  (source-check target source)
  (make-parent-directory* target)
  (call-with-output-file (lock-path target) #:exists 'append
    (lambda (port)
      (unless (port-try-file-lock? port 'exclusive)
        (error 'installation "lifecycle is locked by another operation"))
      (dynamic-wind
        void
        (lambda ()
          (guard target)
          (source-check target source)
          (unless allow-pending?
            (when (or (present? (log-path target)) (present? (temp-path target)))
              (error 'installation "unfinished lifecycle; recover journaled update first")))
          (parameterize ([holder (cons (current-thread) target)] [permit #f])
            (call-with-continuation-barrier thunk)))
        (lambda () (port-file-unlock port))))))

(define (owned? destination)
  (and (holder)
       (eq? (car (holder)) (current-thread))
       (equal? (cdr (holder)) (normal destination))))
(define (call-with-nested-install destination thunk)
  (unless (owned? destination)
    (error 'installation "nested transaction requires lifecycle lock"))
  (parameterize ([permit #t]) (thunk)))
(define (with-install-operation destination thunk #:source [source #f])
  (define target (normal destination))
  (if (and (permit) (owned? target))
      (parameterize ([permit #f])
        (guard target)
        (source-check target source)
        (thunk))
      (with-lifecycle-lock target thunk #:source source)))
