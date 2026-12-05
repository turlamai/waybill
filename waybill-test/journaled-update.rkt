#lang racket/base
(module+ test
  (require rackunit racket/file racket/path
           waybill/install/journaled-update waybill/install/update
           waybill/install/transaction waybill/install/directory)
  (define root (make-temporary-file "waybill-lifecycle-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define source (build-path root "new"))
      (define target (build-path root "app"))
      (define log (path-add-extension target #".waybill-update" #"."))
      (define next (path-add-extension target #".waybill-update-next" #"."))
      (define lock (path-add-extension target #".waybill-lock" #"."))
      (define (approve . _) #t)
      (define (reject . _) #f)
      (display-to-file "new" source)
      (display-to-file "old" target)
      (define (apply-update stop health restart)
        (apply-journaled-file-update! source target
          #:stop stop #:check approve #:health-check health #:restart restart))
      ;; Hold the exact lifecycle lock across a competing apply/recovery.
      (call-with-output-file lock #:exists 'append
        (lambda (port)
          (check-true (port-try-file-lock? port 'exclusive))
          (dynamic-wind
            void
            (lambda ()
              (check-exn #rx"lifecycle is locked"
                         (lambda () (apply-update approve approve approve)))
              (check-exn #rx"lifecycle is locked"
                         (lambda () (recover-journaled-update! target #:quiesce approve #:reconcile approve)))
              (check-exn #rx"locked" (lambda () (install-file! source target)))
              (check-exn #rx"locked" (lambda () (recover-file-install! target)))
              (check-exn #rx"locked" (lambda () (uninstall-file! target)))
              (check-false (pending-update-phase target))
              (check-equal? (file->string target) "old"))
            (lambda () (port-file-unlock port)))))
      (check-exn #rx"source must not alias"
                 (lambda ()
                   (apply-journaled-file-update! lock target
                     #:stop approve #:check approve #:health-check approve #:restart approve)))
      ;; Invalid sources and unrelated raw transactions must not stop
      ;; the application or publish a lifecycle record.
      (define stops 0)
      (define (count-stop . _) (set! stops (add1 stops)) #t)
      (define (attempt input)
        (apply-journaled-file-update! input target
          #:stop count-stop #:check approve #:health-check approve #:restart approve))
      (check-exn #rx"source must be an existing" (lambda () (attempt (build-path root "missing"))))
      (check-exn #rx"source must not alias destination" (lambda () (attempt target)))
      (define foreign (path-add-extension target #".waybill-dir-pending" #"."))
      (define raw-removal (path-add-extension target #".waybill-pending" #"."))
      (display-to-file "remove" raw-removal)
      (check-exn #rx"conflicting filesystem transaction" (lambda () (attempt source)))
      (check-equal? (file->string raw-removal) "remove")
      (delete-file raw-removal)
      (display-to-file "replace" foreign)
      (check-exn #rx"conflicting filesystem transaction" (lambda () (attempt source)))
      (check-equal? (file->string foreign) "replace")
      (delete-file foreign)
      (display-to-file "partial" next)
      (check-exn #rx"unfinished lifecycle" (lambda () (attempt source)))
      (check-equal? (recover-journaled-update! target #:quiesce reject #:reconcile reject) 'clean)
      (check-equal? stops 0)
      (check-false (pending-update-phase target))
      (check-equal? (file->string target) "old")
      ;; An inconsistent pre-existing lifecycle must not recover removal
      ;; markers or an opposite-kind transaction, even when asked to retry.
      (for ([phase '(stop install restart done)])
        (display-to-file (format "waybill-update-v1 file ~a\n" phase) log)
        (display-to-file "remove" raw-removal)
        (check-exn #rx"conflicting filesystem transaction"
          (lambda () (recover-journaled-update! target #:quiesce count-stop #:reconcile approve)))
        (check-equal? (file->string raw-removal) "remove")
        (check-equal? (pending-update-phase target) (cons 'file phase))
        (delete-file raw-removal)
        (delete-file log))
      (display-to-file "waybill-update-v1 file install\n" log)
      (display-to-file "replace" foreign)
      (check-exn #rx"conflicting filesystem transaction"
        (lambda () (recover-journaled-update! target #:quiesce count-stop #:reconcile approve)))
      (check-equal? stops 0)
      (check-equal? (file->string foreign) "replace")
      (delete-file foreign)
      (delete-file log)
      (check-exn exn:fail:update? (lambda () (apply-update reject approve approve)))
      (check-equal? (pending-update-phase target) '(file . stop))
      (check-exn #rx"unfinished lifecycle" (lambda () (install-file! source target)))
      (check-exn #rx"unfinished lifecycle" (lambda () (recover-file-install! target)))
      (check-exn #rx"unfinished lifecycle" (lambda () (uninstall-file! target)))
      (check-exn #rx"unfinished lifecycle" (lambda () (apply-update approve approve approve)))
      (check-exn #rx"quiescent"
                 (lambda () (recover-journaled-update! target #:quiesce reject #:reconcile approve)))
      (check-equal? (pending-update-phase target) '(file . stop))
      (check-equal? (recover-journaled-update! target #:quiesce approve #:reconcile approve)
                    'reconciled)
      (check-exn exn:fail:update? (lambda () (apply-update approve reject approve)))
      (check-equal? (pending-update-phase target) '(file . install))
      (check-equal? (file->string target) "old")
      (check-equal? (recover-journaled-update! target #:quiesce approve #:reconcile approve)
                    'reconciled)
      (check-exn exn:fail:update? (lambda () (apply-update approve approve reject)))
      (check-equal? (pending-update-phase target) '(file . restart))
      (check-equal? (file->string target) "new")
      (check-exn #rx"not reconciled"
                 (lambda () (recover-journaled-update! target #:quiesce approve #:reconcile reject)))
      (check-equal? (pending-update-phase target) '(file . restart))
      (check-equal?
       (recover-journaled-update! target #:quiesce approve
         #:reconcile (lambda (p phase result)
                       (check-equal? phase 'restart)
                       (check-equal? result 'clean)
                       (equal? (file->string p) "new")))
       'reconciled)
      (check-equal? (apply-update
                     (lambda (p)
                       (check-exn #rx"locked" (lambda () (install-file! source p)))
                       #t)
                     (lambda (p)
                       (check-exn #rx"locked" (lambda () (recover-file-install! p)))
                       #t)
                     (lambda (p)
                       (check-exn #rx"locked" (lambda () (install-file! source p)))
                       #t)) target)
      (check-false (pending-update-phase target))
      ;; Simulated process interruption at the published completion boundary.
      (display-to-file "waybill-update-v1 file done\n" log)
      (display-to-file "partial" next)
      (check-equal? (recover-journaled-update! target #:quiesce reject #:reconcile reject)
                    'completed)
      (check-false (file-exists? next))
      (display-to-file "broken journal" log)
      (check-exn #rx"invalid lifecycle journal" (lambda () (pending-update-phase target)))
      (check-equal? (file->string log) "broken journal")
      (delete-file log)
      ;; Existing filesystem rollback journal is recovered before reconciliation.
      (define backup (path-add-extension target #".waybill-old" #"."))
      (define pending (path-add-extension target #".waybill-pending" #"."))
      (display-to-file "previous" backup)
      (display-to-file "replace" pending)
      (display-to-file "waybill-update-v1 file install\n" log)
      (define (confirm-rollback p phase result)
        (check-equal? phase 'install)
        (check-equal? result 'rolled-back)
        (check-equal? (file->string p) "previous"))
      (check-exn #rx"not reconciled"
                 (lambda ()
                   (recover-journaled-update! target #:quiesce approve
                     #:reconcile (lambda (p phase result)
                                   (confirm-rollback p phase result)
                                   #f))))
      (check-false (file-exists? pending))
      (check-false (file-exists? backup))
      (check-equal? (pending-update-phase target) '(file . install))
      (check-equal? (file->bytes log)
                    #"waybill-update-v1 file install recovered rolled-back\n")
      (check-exn #rx"reconcile interrupted"
                 (lambda ()
                   (recover-journaled-update! target #:quiesce approve
                     #:reconcile (lambda (p phase result)
                                   (confirm-rollback p phase result)
                                   (error "reconcile interrupted")))))
      (check-exn #rx"quiescent"
                 (lambda ()
                   (recover-journaled-update! target #:quiesce reject
                     #:reconcile (lambda _ (error "must not call reconciliation")))))
      (check-equal?
       (recover-journaled-update! target #:quiesce approve
         #:reconcile (lambda (p phase result)
                       (confirm-rollback p phase result)
                       #t))
       'reconciled)
      (check-false (file-exists? log))
      (check-equal? (file->string target) "previous")
      (define dir-source (build-path root "prepared"))
      (define dir-target (build-path root "Fixture.app"))
      (make-directory dir-source)
      (display-to-file "directory" (build-path dir-source "version"))
      (check-equal? (apply-journaled-directory-update! dir-source dir-target
                       #:stop approve #:check approve #:health-check approve
                       #:restart (lambda (p)
                                   (check-exn #rx"locked" (lambda () (uninstall-directory! p #:check approve)))
                                   #t))
                    dir-target)
      (check-equal? (file->string (build-path dir-target "version")) "directory")
      (check-false (pending-update-phase dir-target))
      (check-false (pending-update-phase (path->directory-path dir-target)))
      ;; The directory recovery path uses the same persisted outcome.
      (define dir-log (path-add-extension dir-target #".waybill-update" #"."))
      (define dir-backup (path-add-extension dir-target #".waybill-dir-old" #"."))
      (define dir-pending (path-add-extension dir-target #".waybill-dir-pending" #"."))
      (make-directory dir-backup)
      (display-to-file "old directory" (build-path dir-backup "version"))
      (display-to-file "replace" dir-pending)
      (display-to-file "waybill-update-v1 directory install\n" dir-log #:mode 'binary)
      (check-exn #rx"not reconciled"
                 (lambda ()
                   (recover-journaled-update! dir-target #:quiesce approve #:reconcile reject)))
      (check-equal? (file->bytes dir-log)
                    #"waybill-update-v1 directory install recovered rolled-back\n")
      (check-equal?
       (recover-journaled-update! (path->directory-path dir-target) #:quiesce approve
         #:reconcile (lambda (p phase result)
                       (and (eq? phase 'install) (eq? result 'rolled-back)
                            (equal? (file->string (build-path p "version")) "old directory"))))
       'reconciled)
      (check-false (file-exists? dir-log))
      (check-true (file-exists? lock)))
    (lambda () (delete-directory/files root))))
