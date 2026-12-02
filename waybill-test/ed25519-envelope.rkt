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
  (check-exn #rx"untrusted" (lambda () (read-envelope b (lambda (_) #f))))
  (check-exn #rx"verification failed"
             (lambda () (read-envelope a (lambda (_) public-b))))
  (define tampered
    (envelope "a" #"modified payload" (lambda (_) (ed:sign payload seed-a))))
  (check-exn #rx"verification failed" (lambda () (read-envelope tampered resolve)))
  (check-exn #rx"verification failed"
             (lambda () (read-envelope a (lambda (_) #"invalid key")))))
