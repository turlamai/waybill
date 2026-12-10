#lang racket/base
(module+ test
  (require rackunit racket/file racket/tcp racket/async-channel waybill)
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define root (make-temporary-file "waybill-cancel-~a" 'directory))
  (define (cancelled? who)
    (lambda (e)
      (and (exn:fail:waybill:transfer? e)
           (eq? who (exn:fail:waybill:transfer-operation e))
           (eq? 'cancelled (exn:fail:waybill:transfer-reason e))
           (not (exn:fail:waybill:transfer-http-status e)))))
  (define (capture thunk)
    (with-handlers ([exn? values]) (thunk)))
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (define absent (build-path root "absent" "artifact"))
      (display-to-file "old" dest)
      (define posted (semaphore-peek-evt (make-semaphore 1)))
      (check-exn (cancelled? 'receive-artifact!)
                 (lambda ()
                   (receive-artifact! (open-input-bytes #"abc") absent
                                      #:size 3 #:sha256 digest #:maximum-bytes 3
                                      #:cancel-evt posted)))
      (check-exn (cancelled? 'download-artifact!)
                 (lambda ()
                   (download-artifact! "https://example.invalid/a" absent
                                       #:size 3 #:sha256 digest #:maximum-bytes 3
                                       #:cancel-evt posted)))
      (check-exn (cancelled? 'fetch-https-bytes)
                 (lambda ()
                   (fetch-https-bytes "https://example.invalid/a"
                                      #:maximum-bytes 3 #:cancel-evt posted)))
      (check-exn exn:fail:contract?
                 (lambda ()
                   (fetch-https-bytes "https://example.invalid/a"
                                      #:maximum-bytes 3 #:cancel-evt 'bad)))
      ;; Custom persistent events may return zero or several values.
      ;; Neither the event payload nor its arity determines cancellation.
      (for ([event (in-list
                    (list (wrap-evt posted (lambda (_) (values)))
                          (wrap-evt posted (lambda (_) (values #f 'ignored)))
                          (wrap-evt posted (lambda (_) #f))))])
        (check-exn (cancelled? 'receive-artifact!)
                   (lambda ()
                     (receive-artifact! (open-input-bytes #"abc") absent
                                        #:size 3 #:sha256 digest #:maximum-bytes 3
                                        #:cancel-evt event)))
        (check-exn (cancelled? 'download-artifact!)
                   (lambda ()
                     (download-artifact! "https://example.invalid/a" absent
                                         #:size 3 #:sha256 digest #:maximum-bytes 3
                                         #:cancel-evt event)))
        (check-exn (cancelled? 'fetch-https-bytes)
                   (lambda ()
                     (fetch-https-bytes "https://example.invalid/a"
                                        #:maximum-bytes 3 #:cancel-evt event)))
        (check-exn (cancelled? 'fetch-https-file!)
                   (lambda ()
                     (fetch-https-file! "https://example.invalid/a" absent
                                        #:maximum-bytes 3 #:sha256 #f
                                        #:cancel-evt event)))
        (define attempts 0)
        (check-exn (cancelled? 'call-with-transfer-retry)
                   (lambda ()
                     (call-with-transfer-retry
                      (lambda () (set! attempts (add1 attempts)))
                      #:cancel-evt event)))
        (check-equal? attempts 0))
      (check-false (directory-exists? (build-path root "absent")))
      (define-values (in out) (make-pipe))
      (define ready (make-semaphore 0))
      (define stop (make-semaphore 0))
      (define result (make-async-channel))
      (define worker
        (thread
         (lambda ()
           (async-channel-put result
             (capture
              (lambda ()
                (receive-artifact! in dest #:size 3 #:sha256 digest #:maximum-bytes 3
                                   #:stall-timeout-seconds 60
                                   #:on-progress (lambda (_) (semaphore-post ready))
                                   #:cancel-evt (semaphore-peek-evt stop))))))))
      (dynamic-wind
        void
        (lambda ()
          (check-not-false (sync/timeout 5 ready))
          (semaphore-post stop)
          (check-true ((cancelled? 'receive-artifact!) (sync/timeout 5 result)))
          (check-not-false (sync/timeout 5 (thread-dead-evt worker)))
          (check-false (port-closed? in)))
        (lambda ()
          (unless (thread-dead? worker) (kill-thread worker))
          (close-input-port in)
          (close-output-port out)))
      ;; A request from validation must still prevent final publication.
      (define verify-stop (make-semaphore 0))
      (check-exn (cancelled? 'receive-artifact!)
                 (lambda ()
                   (receive-artifact! (open-input-bytes #"abc") dest
                                      #:size 3 #:sha256 digest #:maximum-bytes 3
                                      #:cancel-evt (semaphore-peek-evt verify-stop)
                                      #:validate (lambda (_) (semaphore-post verify-stop) #t))))
      ;; Each network fixture accepts TCP but never completes TLS. Cancel
      ;; only after acceptance so the outer worker owns live resources.
      (define (cancel-network who perform)
        (define owner (make-custodian))
        (define connected (make-semaphore 0))
        (define signal (make-semaphore 0))
        (define result (make-async-channel))
        (dynamic-wind
          void
          (lambda ()
            (parameterize ([current-custodian owner])
              (define listener (tcp-listen 0 4 #t "127.0.0.1"))
              (define-values (_host port _remote-host _remote-port)
                (tcp-addresses listener #t))
              (thread
               (lambda ()
                 (define-values (in out) (tcp-accept listener))
                 (semaphore-post connected)
                 (sync never-evt)))
              (define worker
                (thread
                 (lambda ()
                   (async-channel-put result
                     (capture (lambda ()
                                (perform (format "https://127.0.0.1:~a/a" port)
                                         (semaphore-peek-evt signal))))))))
              (check-not-false (sync/timeout 10 connected))
              (semaphore-post signal)
              (check-true ((cancelled? who) (sync/timeout 5 result)))
              (check-not-false (sync/timeout 5 (thread-dead-evt worker)))))
          (lambda () (custodian-shutdown-all owner))))
      (cancel-network 'download-artifact!
                      (lambda (url cancel)
                        (download-artifact! url dest #:size 3 #:sha256 digest #:maximum-bytes 3
                                            #:connect-timeout-seconds 60
                                            #:total-timeout-seconds 60 #:cancel-evt cancel)))
      (cancel-network 'fetch-https-bytes
                      (lambda (url cancel)
                        (fetch-https-bytes url #:maximum-bytes 3
                                           #:connect-timeout-seconds 60
                                           #:total-timeout-seconds 60 #:cancel-evt cancel)))
      (check-equal? (file->string dest) "old")
      (check-equal? (directory-list root) (list (string->path "artifact")))
      (check-equal? (receive-artifact! (open-input-bytes #"abc") dest
                                       #:size 3 #:sha256 digest #:maximum-bytes 3
                                       #:cancel-evt (semaphore-peek-evt (make-semaphore 0)))
                    dest)
      (check-equal? (file->bytes dest) #"abc"))
    (lambda () (delete-directory/files root))))
