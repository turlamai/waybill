#lang racket/base
(module+ test
  (require rackunit racket/file waybill)
  ;; Consumer-shaped adapter, not either product's implementation.
  ;; Exercise the public contract without matching native diagnostic text.
  (define root (make-temporary-file "waybill-consumer-contract-~a" 'directory))
  (define sha "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (struct exn:fail:consumer exn:fail (reason) #:transparent)
  (define (translate thunk)
    (with-handlers ([exn:fail:waybill:transfer?
                     (lambda (e)
                       (case (exn:fail:waybill:transfer-reason e)
                         [(size-mismatch byte-limit digest-mismatch)
                          (raise (exn:fail:consumer "consumer integrity failure"
                                                   (current-continuation-marks)
                                                   (exn:fail:waybill:transfer-reason e)))]
                         [else (raise e)]))])
      (thunk)))
  (define (consumer-reason? reason)
    (lambda (e)
      (and (exn:fail:consumer? e) (eq? reason (exn:fail:consumer-reason e)))))
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "candidate"))
      (display-to-file "old" dest)
      (define called 0)
      (define reports '())
      (define (check-staged p)
        (set! called (add1 called))
        (check-false (equal? p dest))
        (check-equal? (file->bytes dest) #"old")
        (check-equal? (file->bytes p) #"abc")
        (check-equal? (car reports) 3))
      (define (receive body validator #:cancel [cancel #f])
        (set! reports '())
        (translate
         (lambda ()
           (receive-artifact! (open-input-bytes body) dest
                              #:size 3 #:sha256 sha #:maximum-bytes 8
                              #:validate validator #:cancel-evt cancel
                              #:on-progress (lambda (n) (set! reports (cons n reports)))))))
      (for ([body (in-list '(#"ab" #"abcd" #"abd"))]
            [reason (in-list '(size-mismatch byte-limit digest-mismatch))])
        (check-exn (consumer-reason? reason) (lambda () (receive body check-staged)))
        (check-equal? called 0)
        (check-equal? (file->bytes dest) #"old"))
      (check-exn
       (lambda (e)
         (and (exn:fail:waybill:transfer? e)
              (eq? 'validation-rejected (exn:fail:waybill:transfer-reason e))
              (not (retryable-transfer-failure? e))))
       (lambda () (receive #"abc" (lambda (p) (check-staged p) #f))))
      (check-equal? called 1)
      (check-equal? (file->bytes dest) #"old")
      (define rejected (exn:fail:consumer "product signature rejected"
                                          (current-continuation-marks) 'signature))
      (check-exn (lambda (e) (eq? rejected e))
                 (lambda ()
                   (receive #"abc" (lambda (p) (check-staged p) (raise rejected)))))
      (check-equal? called 2)
      (check-equal? (file->bytes dest) #"old")
      (define stop (make-semaphore 0))
      (check-exn
       (lambda (e)
         (and (exn:fail:waybill:transfer? e)
              (eq? 'cancelled (exn:fail:waybill:transfer-reason e))
              (not (retryable-transfer-failure? e))))
       (lambda ()
         (receive #"abc" (lambda (p) (check-staged p) (semaphore-post stop) p)
                  #:cancel (semaphore-peek-evt stop))))
      (check-equal? called 3)
      (check-equal? (file->bytes dest) #"old")
      ;; A read-only signature callback returning the path is compatible.
      (check-equal? (receive #"abc" (lambda (p) (check-staged p) p)) dest)
      (check-equal? called 4)
      (check-equal? (file->bytes dest) #"abc")
      (check-equal? (verify-artifact! dest 3 sha #:validate
                                     (lambda (p) (check-equal? p dest) (void)))
                    dest)
      (check-equal? (directory-list root) (list (string->path "candidate"))))
    (lambda () (delete-directory/files root))))
