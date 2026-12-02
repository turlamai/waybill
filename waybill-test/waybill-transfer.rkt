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
      (check-exn #rx"size" (lambda () (receive #"ab")))
      (check-exn #rx"byte limit" (lambda () (receive #"abcd")))
      (check-exn #rx"SHA-256" (lambda () (receive #"xyz")))
      (check-exn #rx"rejected" (lambda () (receive #"abc" #:validate (lambda (_) #f))))
      (check-exn #rx"signature" (lambda () (receive #"abc" #:validate (lambda (_) (error 'test "signature")))))
      (check-exn #rx"limit" (lambda () (receive #"abc" #:size 5)))
      (check-equal? (file->bytes dest) #"abc")
      (check-equal? (directory-list root) (list (string->path "artifact")))
      (check-exn #rx"HTTPS" (lambda ()
        (download-artifact! "http://example.invalid/a" dest #:size 3 #:sha256 digest #:maximum-bytes 4)))
      (define-values (in out) (make-pipe))
      (dynamic-wind void
        (lambda ()
          (check-exn #rx"stalled" (lambda ()
            (receive-artifact! in dest #:size 3 #:sha256 digest #:maximum-bytes 4
                               #:stall-timeout-seconds 0.05))))
        (lambda () (close-input-port in) (close-output-port out)))
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda () (delete-directory/files root))))
