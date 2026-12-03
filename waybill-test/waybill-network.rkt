#lang racket/base
(module+ test
  (require rackunit racket/file racket/port waybill)
  ;; Invalid initial URLs must leave the existing destination untouched.
  (define root (make-temporary-file "waybill-network-~a" 'directory))
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (call-with-output-file dest (lambda (out) (write-bytes #"old" out)))
      (for ([url (in-list '("http://localhost/artifact"
                              "file:///tmp/artifact"
                              "https://user@localhost/artifact"))])
          (check-exn #rx"HTTPS" (lambda ()
            (download-artifact! url dest #:size 3 #:sha256 digest #:maximum-bytes 3))))
      (define-values (in out) (make-pipe))
      (define ready (make-semaphore 0))
      (define worker
        (thread
         (lambda ()
           (with-handlers ([exn:break? void])
             (receive-artifact! in dest #:size 3 #:sha256 digest
                                #:maximum-bytes 3
                                #:on-progress (lambda (_) (semaphore-post ready)))))))
      (dynamic-wind
        void
        (lambda ()
          (check-not-false (sync/timeout 5 ready))
          (break-thread worker)
          (check-not-false (sync/timeout 5 (thread-dead-evt worker))))
        (lambda ()
          (unless (thread-dead? worker) (kill-thread worker))
          (close-input-port in)
          (close-output-port out)))
      (check-equal? (file->bytes dest) #"old")
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda () (delete-directory/files root))))
