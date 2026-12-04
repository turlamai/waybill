#lang racket/base
(module+ test
  (require rackunit racket/file racket/system
           waybill/install/process waybill/install/transaction)
  (define racket-exe
    (or (find-executable-path "racket")
        (error 'health-check-test "Racket executable is not on PATH")))
  (define (probe expression #:timeout [timeout 15])
    (run-health-check! racket-exe
                       #:arguments (list "-e" expression)
                       #:timeout-seconds timeout))
  (check-true (probe "(exit 0)"))
  (check-false (probe "(exit 7)"))
  (check-false (probe "(sleep 30)" #:timeout 0.25))
  (check-true
   (probe "(begin (display (make-string 262144 #\\x)) (display (make-string 262144 #\\y) (current-error-port)) (exit 0))"))
  (check-true (probe "(exit (if (eof-object? (read-byte)) 0 1))"))
  (for ([bad (list 0 -1 +inf.0 +nan.0)])
    (check-exn exn:fail:contract?
               (lambda () (run-health-check! racket-exe #:timeout-seconds bad))))
  (check-exn exn:fail:contract? (lambda () (run-health-check! "relative")))
  (check-exn exn:fail:contract?
             (lambda () (run-health-check! racket-exe #:arguments '(1))))
  (define scratch (make-temporary-file "waybill-probe-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define source (build-path scratch "source"))
      (define target (build-path scratch "installed"))
      (display-to-file "new" source)
      (display-to-file "old" target)
      (display-to-file "ready" (build-path scratch "marker"))
      (check-true
       (run-health-check! racket-exe #:working-directory scratch
                          #:arguments '("-e" "(exit (if (file-exists? \"marker\") 0 1))")))
      (check-exn #rx"health check"
                 (lambda ()
                   (install-file! source target
                                  #:health-check (lambda (_) (probe "(exit 3)")))))
      (check-equal? (file->string target) "old")
      (check-exn #rx"health check"
                 (lambda ()
                   (install-file! source target
                                  #:health-check (lambda (_) (probe "(sleep 30)" #:timeout 0.25)))))
      (check-equal? (file->string target) "old")
      (check-equal?
       (install-file! source target #:health-check (lambda (_) (probe "(exit 0)")))
       target)
      (check-equal? (file->string target) "new")
      (check-equal? (recover-file-install! target) 'clean))
    (lambda () (delete-directory/files scratch))))
