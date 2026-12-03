#lang racket/base
(module+ test
  (require rackunit racket/port waybill/manifest/envelope)
  (define output (open-output-bytes))
  (write-signed-envelope #"payload" "test" (lambda (_) (make-bytes 64 7)) output)
  (define raw (get-output-bytes output))
  (define calls 0)
  (define (resolve id)
    (set! calls (add1 calls))
    (and (equal? id "test") 'key))
  (define (verify key payload sig)
    (and (eq? key 'key) (bytes=? payload #"payload") (bytes=? sig (make-bytes 64 7))))
  (define input (open-input-bytes raw))
  (check-equal? (verify-signed-envelope input resolve verify values
                                        #:maximum-bytes (bytes-length raw))
                #"payload")
  (check-false (port-closed? input))
  (check-equal? calls 1)
  (define oversized (open-input-bytes (bytes-append raw (make-bytes 100 32))))
  (check-exn #rx"exceeds configured byte limit"
             (lambda () (verify-signed-envelope oversized resolve verify values
                                                #:maximum-bytes (bytes-length raw))))
  (check-equal? (file-position oversized) (add1 (bytes-length raw)))
  (check-false (port-closed? oversized))
  (check-equal? calls 1)
  (check-exn exn:fail:contract?
             (lambda () (verify-signed-envelope (open-input-bytes raw)
                                                resolve verify values #:maximum-bytes 0))))
