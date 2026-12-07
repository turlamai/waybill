#lang racket/base
(module+ test
  (require rackunit racket/file racket/async-channel waybill)
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define root (make-temporary-file "waybill-retry-~a" 'directory))
  (define (capture thunk)
    (with-handlers ([exn? values]) (thunk)))
  (define (cancelled? e)
    (and (exn:fail:waybill:transfer? e)
         (eq? 'cancelled (exn:fail:waybill:transfer-reason e))))
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (display-to-file "old" dest)
      (define (receive bytes)
        (receive-artifact! (open-input-bytes bytes) dest
                           #:size 3 #:sha256 digest #:maximum-bytes 3))
      (define-values (in out) (make-pipe))
      (define timeout
        (dynamic-wind
          void
          (lambda ()
            (capture
             (lambda ()
               (receive-artifact! in dest #:size 3 #:sha256 digest #:maximum-bytes 3
                                  #:stall-timeout-seconds 0.05))))
          (lambda () (close-input-port in) (close-output-port out))))
      (check-true (retryable-transfer-failure? timeout))
      (check-false (retryable-transfer-failure? #f))
      (check-false (retryable-transfer-failure? (capture (lambda () (receive #"bad")))))
      (check-false (retryable-transfer-failure? (capture (lambda () (receive #"a")))))
      (check-false (retryable-transfer-failure? (capture (lambda () (receive #"abcd")))))
      (define count 0)
      (define delays '())
      (check-equal?
       (call-with-transfer-retry
        (lambda ()
          (set! count (add1 count))
          (if (< count 4) (raise timeout) (receive #"abc")))
        #:maximum-attempts 4
        #:initial-delay-seconds 1/1000 #:maximum-delay-seconds 1/500
        #:on-retry (lambda (number failure delay)
                     (check-eq? failure timeout)
                     (set! delays (cons (list number delay) delays))))
       dest)
      (check-equal? count 4)
      (check-equal? (reverse delays) '((1 1/1000) (2 1/500) (3 1/500)))
      (set! count 0)
      (check-exn (lambda (e) (eq? e timeout))
                 (lambda ()
                   (call-with-transfer-retry
                    (lambda () (set! count (add1 count)) (raise timeout))
                    #:maximum-attempts 2 #:initial-delay-seconds 0)))
      (check-equal? count 2)
      (set! count 0)
      (define permanent (capture (lambda () (receive #"bad"))))
      (check-exn (lambda (e) (eq? e permanent))
                 (lambda ()
                   (call-with-transfer-retry
                    (lambda () (set! count (add1 count)) (raise permanent)))))
      (check-equal? count 1)
      (define callback-error (exn:fail "observer failure" (current-continuation-marks)))
      (check-exn (lambda (e) (eq? e callback-error))
                 (lambda ()
                   (call-with-transfer-retry (lambda () (raise timeout))
                     #:on-retry (lambda (_n _failure _delay) (raise callback-error)))))
      (define pre-cancel (semaphore-peek-evt (make-semaphore 1)))
      (check-exn cancelled?
                 (lambda () (call-with-transfer-retry (lambda () (error 'test "unexpected attempt"))
                                                       #:cancel-evt pre-cancel)))
      (define signal (make-semaphore 0))
      (define retry-ready (make-semaphore 0))
      (define result (make-async-channel))
      (set! count 0)
      (define worker
        (thread
         (lambda ()
           (async-channel-put
            result
            (capture
             (lambda ()
               (call-with-transfer-retry
                (lambda () (set! count (add1 count)) (raise timeout))
                #:initial-delay-seconds 60 #:maximum-delay-seconds 60
                #:cancel-evt (semaphore-peek-evt signal)
                #:on-retry (lambda (_n _e _d) (semaphore-post retry-ready)))))))))
      (dynamic-wind
        void
        (lambda ()
          (check-not-false (sync/timeout 5 retry-ready))
          (semaphore-post signal)
          (check-true (cancelled? (sync/timeout 5 result)))
          (check-not-false (sync/timeout 5 (thread-dead-evt worker)))
          (check-equal? count 1))
        (lambda () (unless (thread-dead? worker) (kill-thread worker))))
      (for ([bad (in-list '(0 -1 1.5 +inf.0 #f))])
        (check-exn exn:fail:contract?
                   (lambda () (call-with-transfer-retry void #:maximum-attempts bad))))
      (for ([bad (in-list '(-1 +inf.0 +nan.0 #f))])
        (check-exn exn:fail:contract?
                   (lambda () (call-with-transfer-retry void #:initial-delay-seconds bad)))
        (check-exn exn:fail:contract?
                   (lambda () (call-with-transfer-retry void #:maximum-delay-seconds bad))))
      (check-exn exn:fail:contract?
                 (lambda () (call-with-transfer-retry void
                               #:initial-delay-seconds 2 #:maximum-delay-seconds 1)))
      (check-equal? (call-with-values
                     (lambda () (call-with-transfer-retry (lambda () (values 'a 'b)))) list)
                    '(a b))
      (check-equal? (file->bytes dest) #"abc")
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda () (delete-directory/files root))))
