#lang racket/base
(module+ test
  (require rackunit (prefix-in ed: ed25519)
           waybill/manifest/envelope waybill/manifest/ed25519)
  ;; Fixed test-only seeds, never production signing keys.
  (define seed-a (make-bytes 32 1))
  (define seed-b (make-bytes 32 2))
  (define public-a (ed:secret->public seed-a))
  (define public-b (ed:secret->public seed-b))
  (define payload #"{\"version\":\"1.2.3\"}")
  (define (envelope id message signer)
    (define out (open-output-bytes))
    (write-signed-envelope message id signer out)
    (get-output-bytes out))
  (define a (envelope "a" payload (lambda (p) (ed:sign p seed-a))))
  (define b (envelope "b" payload (lambda (p) (ed:sign p seed-b))))
  (define (resolve id)
    (cond [(equal? id "a") public-a] [(equal? id "b") public-b] [else #f]))
  (define (read-envelope bytes resolver)
    (verify-ed25519-envelope (open-input-bytes bytes) resolver values))
  (check-equal? (read-envelope a resolve) payload)
  (check-equal? (read-envelope b resolve) payload)
  ;; The high-level verifier must preserve the low-level limit and caller
  ;; ownership of the input port, without calling trust or parse hooks on
  ;; oversized input.
  (check-equal? default-envelope-maximum-bytes (* 4 1024 1024))
  (define resolved 0)
  (define parsed 0)
  (define (counting-resolver id)
    (set! resolved (add1 resolved))
    (resolve id))
  (define (counting-parser bytes)
    (set! parsed (add1 parsed))
    bytes)
  (define exact (open-input-bytes a))
  (check-equal? (verify-ed25519-envelope exact counting-resolver counting-parser
                                        #:maximum-bytes (bytes-length a)) payload)
  (check-false (port-closed? exact))
  (check-equal? (list resolved parsed) '(1 1))
  (define limit (sub1 (bytes-length a)))
  (define oversized (open-input-bytes (bytes-append a #"extra")))
  (check-exn #rx"exceeds configured byte limit"
             (lambda () (verify-ed25519-envelope oversized counting-resolver counting-parser
                                                 #:maximum-bytes limit)))
  (check-equal? (file-position oversized) (add1 limit))
  (check-false (port-closed? oversized))
  (for ([invalid (in-list (list 0 -1 1.5 +inf.0 #f "4"))])
    (define input (open-input-bytes a))
    (check-exn exn:fail:contract?
               (lambda () (verify-ed25519-envelope input counting-resolver counting-parser
                                                   #:maximum-bytes invalid)))
    (check-equal? (file-position input) 0)
    (check-false (port-closed? input)))
  (check-equal? (list resolved parsed) '(1 1))
  (check-exn #rx"untrusted" (lambda () (read-envelope b (lambda (_) #f))))
  (check-exn #rx"verification failed"
             (lambda () (read-envelope a (lambda (_) public-b))))
  (define tampered
    (envelope "a" #"modified payload" (lambda (_) (ed:sign payload seed-a))))
  (check-exn #rx"verification failed" (lambda () (read-envelope tampered resolve)))
  (check-exn #rx"verification failed"
             (lambda () (read-envelope a (lambda (_) #"invalid key")))))
