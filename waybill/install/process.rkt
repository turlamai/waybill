#lang racket/base
(require racket/port racket/path)
(provide run-health-check!)

;; Run a caller-owned short-lived diagnostic executable, not the long-lived
;; application itself. Do not invoke a shell or collect unbounded output.
;; The probe must not spawn descendants or keep the installation locked.
(define (run-health-check! executable
                           #:arguments [arguments '()]
                           #:timeout-seconds [timeout 30]
                           #:working-directory [working-directory (current-directory)])
  (unless (and (path-string? executable)
               (complete-path? executable))
    (raise-argument-error 'run-health-check! "absolute executable path" executable))
  (unless (and (list? arguments)
               (andmap (lambda (arg)
                         (and (string? arg) (for/and ([ch (in-string arg)]) (not (char=? ch #\nul)))))
                       arguments))
    (raise-argument-error 'run-health-check! "list of strings without NUL" arguments))
  (unless (and (real? timeout) (positive? timeout) (< timeout +inf.0))
    (raise-argument-error 'run-health-check! "finite-positive-real?" timeout))
  (unless (and (path-string? working-directory) (directory-exists? working-directory))
    (raise-argument-error 'run-health-check! "existing working directory" working-directory))
  ;; Windows batch scripts are not direct native executable probes.
  (when (and (eq? (system-type 'os) 'windows)
             (regexp-match? #px"(?i:[.](bat|cmd)$)" (path->string (if (path? executable) executable (string->path executable)))))
    (error 'run-health-check! "batch scripts are not supported"))
  (define owner (make-custodian))
  (define process #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize ([current-custodian owner]
                     [current-directory (path->complete-path working-directory)]
                     [current-subprocess-custodian-mode 'kill]
                     [subprocess-group-enabled #f])
        (parameterize-break #f
          (define-values (child output input _error)
            (apply subprocess #f #f 'stdout executable arguments))
          (set! process child)
          ;; No input is provided. Drain combined output without retaining it,
          ;; including output exceeding the OS pipe capacity.
          (close-output-port input)
          (thread
           (lambda ()
             (with-handlers ([exn:fail? void])
               (copy-port output (open-output-nowhere))))))
        (and (sync/timeout/enable-break timeout process)
             (zero? (subprocess-status process)))))
    (lambda ()
      ;; Always terminate and reap the direct child before an installation
      ;; callback can return or unwind into rollback.
      (parameterize-break #f
        (dynamic-wind
          void
          (lambda ()
            (when process
              (subprocess-kill process #t)
              (subprocess-wait process)))
          (lambda () (custodian-shutdown-all owner)))))))
