#lang racket/base
(module+ test
  (require rackunit racket/file waybill)
  (define root (make-temporary-file "waybill-test-~a" 'directory))
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (define (receive bytes #:size [size 3] #:sha [sha digest] #:validate [validate void])
        (receive-artifact! (open-input-bytes bytes) dest #:size size #:sha256 sha
                           #:maximum-bytes 4 #:validate validate))
      ;; Reject invalid limits before creating a destination parent, reading
      ;; input, loading TLS roots or attempting a network connection.
      (define absent-parent (build-path root "not-created"))
      (define absent-dest (build-path absent-parent "artifact"))
      (define (unexpected-progress _) (error 'test "unexpected progress"))
      (for ([bad (in-list (list 0 -1 +inf.0 -inf.0 +nan.0 "1" #f))])
        (check-exn #rx"receive-artifact!: contract violation"
                   (lambda ()
                     (receive-artifact! (open-input-bytes #"abc") absent-dest
                                        #:size 3 #:sha256 digest #:maximum-bytes 4
                                        #:on-progress unexpected-progress
                                        #:stall-timeout-seconds bad)))
        (check-exn #rx"download-artifact!: contract violation"
                   (lambda ()
                     (download-artifact! "http://example.invalid/a" absent-dest
                                         #:size 3 #:sha256 digest #:maximum-bytes 4
                                         #:on-progress unexpected-progress
                                         #:stall-timeout-seconds bad))))
      (for ([bad (in-list (list 0 -1 +inf.0 -inf.0 +nan.0 "1"))])
        (check-exn #rx"receive-artifact!: contract violation"
                   (lambda ()
                     (receive-artifact! (open-input-bytes #"abc") absent-dest
                                        #:size 3 #:sha256 digest #:maximum-bytes 4
                                        #:total-timeout-seconds bad)))
        (check-exn #rx"download-artifact!: contract violation"
                   (lambda ()
                     (download-artifact! "http://example.invalid/a" absent-dest
                                         #:size 3 #:sha256 digest #:maximum-bytes 4
                                         #:total-timeout-seconds bad))))
      (check-false (directory-exists? absent-parent))
      (define (failure operation reason message)
        (lambda (e)
          (and (exn:fail:waybill:transfer? e)
               (eq? operation (exn:fail:waybill:transfer-operation e))
               (eq? reason (exn:fail:waybill:transfer-reason e))
               (not (exn:fail:waybill:transfer-http-status e))
               (regexp-match? message (exn-message e)))))
      (define reports '())
      (check-equal?
       (receive-artifact! (open-input-bytes #"abc") dest
                          #:size 3 #:sha256 digest #:maximum-bytes 4
                          #:progress-every 10
                          #:on-progress (lambda (n) (set! reports (cons n reports))))
       dest)
      (check-equal? (reverse reports) '(0 3))
      (for ([interval (in-list '(0 -1 1.5))])
        (check-exn exn:fail:contract?
                   (lambda ()
                     (receive-artifact! (open-input-bytes #"abc") dest
                                        #:size 3 #:sha256 digest #:maximum-bytes 4
                                        #:progress-every interval))))
      (check-equal? (receive #"abc") dest)
      (check-equal? (file->bytes dest) #"abc")
      (check-exn (failure 'verify-artifact! 'size-mismatch #rx"size") (lambda () (receive #"ab")))
      (check-exn (failure 'receive-artifact! 'byte-limit #rx"byte limit") (lambda () (receive #"abcd")))
      (check-exn (failure 'verify-artifact! 'digest-mismatch #rx"SHA-256") (lambda () (receive #"xyz")))
      (check-exn (failure 'verify-artifact! 'validation-rejected #rx"rejected") (lambda () (receive #"abc" #:validate (lambda (_) #f))))
      (define callback-error (exn:fail "signature callback failed" (current-continuation-marks)))
      (check-exn (lambda (e) (eq? e callback-error))
                 (lambda () (receive #"abc" #:validate (lambda (_) (raise callback-error)))))
      (check-exn (failure 'receive-artifact! 'invalid-size-limit #rx"limit") (lambda () (receive #"abc" #:size 5)))
      (check-equal? (file->bytes dest) #"abc")
      (check-equal? (directory-list root) (list (string->path "artifact")))
      (check-exn (failure 'download-artifact! 'url-policy #rx"HTTPS") (lambda ()
        (download-artifact! "http://example.invalid/a" dest #:size 3 #:sha256 digest #:maximum-bytes 4)))
      (define-values (in out) (make-pipe))
      (dynamic-wind void
        (lambda ()
          (check-exn (failure 'receive-artifact! 'stall-timeout #rx"stalled") (lambda ()
            (receive-artifact! in dest #:size 3 #:sha256 digest #:maximum-bytes 4
                               #:stall-timeout-seconds 0.05))))
        (lambda () (close-input-port in) (close-output-port out)))
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda () (delete-directory/files root))))
