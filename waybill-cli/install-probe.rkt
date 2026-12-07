#lang racket/base
(require racket/path waybill waybill/install/process)
(provide probe-arguments make-checked-probe check-probe!
         checked-install-health exn:fail:health-probe?)

(define probe-arguments '("--probe" "EXECUTABLE" "SIZE" "SHA256" "TIMEOUT_SECONDS" "ARG..."))
(struct checked-probe (executable size digest timeout arguments) #:transparent)
(struct exn:fail:health-probe exn:fail () #:transparent)

(define (make-checked-probe executable size digest timeout arguments invalid)
  (unless (and (path-string? executable) (complete-path? executable)
               (<= 1 timeout 300)
               (<= (length arguments) 64)
               (andmap (lambda (arg)
                         (and (<= (string-length arg) 4096)
                              (for/and ([ch (in-string arg)]) (not (char=? ch #\nul)))))
                       arguments))
    (invalid))
  (checked-probe executable size digest timeout arguments))

(define (check-probe! probe)
  (define path (checked-probe-executable probe))
  (unless (file-exists? path) (error 'install-probe "probe executable unavailable"))
  (verify-artifact! path (checked-probe-size probe) (checked-probe-digest probe))
  (void))

(define (checked-install-health check probe)
  (lambda (target)
    (check target)
    (when probe
      (check-probe! probe)
      (unless (run-health-check!
               (checked-probe-executable probe)
               #:arguments (checked-probe-arguments probe)
               #:timeout-seconds (checked-probe-timeout probe)
               #:working-directory (path-only target))
        (raise (exn:fail:health-probe "installation health probe failed"
                                      (current-continuation-marks))))
      (check target))
    #t))
