#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/system racket/tcp racket/port
           openssl waybill waybill-cli/commands)
  (define cli (find-executable-path "openssl"))
  (when cli
    (define root (make-temporary-file "waybill-ca-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define (p name) (build-path root name))
        (define (generate name cn)
          (unless (system* cli "req" "-x509" "-newkey" "rsa:2048" "-nodes"
                           "-keyout" (p (string-append name ".key"))
                           "-out" (p (string-append name ".pem"))
                           "-subj" (string-append "/CN=" cn) "-days" "1")
            (error 'tls-test "certificate generation failed")))
        (generate "server" "localhost")
        (generate "other" "other")
        (define ctx (ssl-make-server-context 'auto))
        (ssl-load-certificate-chain! ctx (p "server.pem"))
        (ssl-load-private-key! ctx (p "server.key"))
        (define listener (ssl-listen 0 4 #t "127.0.0.1" ctx))
        (define-values (_host port _remote-host _remote-port) (ssl-addresses listener #t))
        (define release-stalled-body (make-semaphore 0))
        (define retry-requests 0)
        (define service-retry-requests 0)
        (define worker
          (thread
           (lambda ()
             (let loop ()
               (with-handlers ([exn:fail? void])
                 (define-values (in out) (ssl-accept listener))
                 (dynamic-wind
                   void
                   (lambda ()
                     (define request (read-bytes-line in 'any))
                     (let read-headers ()
                       (define line (read-bytes-line in 'any))
                       (unless (or (eof-object? line) (equal? line #"")) (read-headers)))
                     (cond
                       [(and (bytes? request) (regexp-match? #rx#"^GET /redirect " request))
                        (write-bytes #"HTTP/1.1 302 Found\r\nLocation: /artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /downgrade " request))
                        (write-bytes #"HTTP/1.1 302 Found\r\nLocation: http://localhost/artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /retry-once " request))
                        (set! retry-requests (add1 retry-requests))
                        (if (= retry-requests 1)
                            (write-bytes #"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                            (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out))]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /service-retry " request))
                        (set! service-retry-requests (add1 service-retry-requests))
                        (if (= service-retry-requests 1)
                            (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nRetry-After: 0\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                            (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out))]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /bad-retry " request))
                        (write-bytes #"HTTP/1.1 502 Bad Gateway\r\nRetry-After: invalid\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /no-retry-header " request))
                        (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /rate-limit " request))
                        (write-bytes #"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 60\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /missing " request))
                        (write-bytes #"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /close-delimited " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /empty " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /stall-body " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\na" out)
                        (flush-output out)
                        ;; Hold the incomplete body until the client test exits.
                        (sync release-stalled-body)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /stall-headers " request))
                        ;; TLS has completed and the full request was received.
                        ;; Do not send any response headers; wait for cleanup.
                        (sync never-evt)]
                       [else
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)])
                     (flush-output out))
                   (lambda () (close-input-port in) (close-output-port out))))
               (loop)))))
        (dynamic-wind
          void
          (lambda ()
            (define dest (p "artifact"))
            (define (download host ca)
              (download-artifact! (format "https://~a:~a/artifact" host port) dest
                                  #:size 3
                                  #:sha256 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                                  #:maximum-bytes 3 #:total-timeout-seconds 10
                                  #:trusted-ca-file ca))
            (check-equal? (download "localhost" (p "server.pem")) dest)
            (check-equal? (file->bytes dest) #"abc")
            (check-exn #rx"(?i:certificate|verify|hostname)" (lambda () (download "localhost" (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)" (lambda () (download "127.0.0.1" (p "server.pem"))))
            (check-equal? (file->bytes dest) #"abc")
            (define (download-cli host ca)
              (run-cli (vector "download" (format "https://~a:~a/artifact" host port)
                               (path->string dest) "3"
                               "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                               "3" "--ca-file" (path->string ca))))
            (display-to-file "previous" dest #:exists 'replace)
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (download-cli "localhost" (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (download-cli "127.0.0.1" (p "server.pem"))))
            (check-equal? (file->bytes dest) #"previous")
            (download-cli "localhost" (p "server.pem"))
            (check-equal? (file->bytes dest) #"abc")
            ;; Explicit deadline exercises the connection worker on the
            ;; successful TLS path, and again at each HTTPS redirect hop.
            (define (bounded-download route [seconds 10])
              (download-artifact! (format "https://localhost:~a/~a" port route) dest
                                  #:size 3
                                  #:sha256 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                                  #:maximum-bytes 3 #:connect-timeout-seconds seconds
                                  #:stall-timeout-seconds 20 #:total-timeout-seconds 30
                                  #:trusted-ca-file (p "server.pem")))
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (bounded-download "artifact") dest)
            (check-equal? (file->bytes dest) #"abc")
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (bounded-download "redirect") dest)
            (check-equal? (file->bytes dest) #"abc")
            (display-to-file "previous" dest #:exists 'replace)
            (check-exn #rx"HTTPS" (lambda () (bounded-download "downgrade")))
            (check-equal? (file->bytes dest) #"previous")
            (define before (directory-list root))
            (define (fetch route #:limit [limit 3] #:host [host "localhost"]
                           #:ca [ca (p "server.pem")])
              (fetch-https-bytes (format "https://~a:~a/~a" host port route)
                                 #:maximum-bytes limit #:trusted-ca-file ca))
            (define fetched (fetch "artifact"))
            (check-equal? fetched #"abc")
            (check-true (immutable? fetched))
            (check-equal? (fetch "artifact" #:limit 4) #"abc")
            (check-equal? (fetch "empty") #"")
            (check-equal? (fetch "redirect") #"abc")
            (define retry-statuses '())
            (check-equal?
             (call-with-transfer-retry
              (lambda () (fetch "retry-once"))
              #:initial-delay-seconds 0
              #:on-retry (lambda (number failure delay)
                           (set! retry-statuses
                                 (cons (list number
                                             (exn:fail:waybill:transfer-http-status failure)
                                             delay) retry-statuses))))
             #"abc")
            (check-equal? retry-requests 2)
            (check-equal? retry-statuses '((1 502 0)))
            (check-equal?
             (call-with-transfer-retry
              (lambda () (fetch "service-retry"))
              #:initial-delay-seconds 0
              #:on-retry
              (lambda (_number failure delay)
                (check-equal? (exn:fail:waybill:transfer-http-status failure) 503)
                (check-equal? (exn:fail:waybill:transfer-retry-after failure) 0)
                (check-equal? delay 0)))
             #"abc")
            (check-equal? service-retry-requests 2)
            (define no-retry-count 0)
            (for ([route (in-list '("missing" "bad-retry" "no-retry-header"))]
                  [status (in-list '(404 502 503))])
              (check-exn (lambda (e)
                           (and (exn:fail:waybill:transfer? e)
                                (equal? status (exn:fail:waybill:transfer-http-status e))
                                (not (retryable-transfer-failure? e))))
                         (lambda ()
                           (call-with-transfer-retry
                            (lambda () (set! no-retry-count (add1 no-retry-count))
                                       (fetch route))
                            #:initial-delay-seconds 0))))
            (check-equal? no-retry-count 3)
            ;; A valid server delay larger than the local budget is not
            ;; shortened, even if another attempt would otherwise fit.
            (define rate-count 0)
            (check-exn
             (lambda (e)
               (and (retryable-transfer-failure? e)
                    (equal? 429 (exn:fail:waybill:transfer-http-status e))
                    (equal? 60 (exn:fail:waybill:transfer-retry-after e))))
             (lambda ()
               (call-with-transfer-retry
                (lambda () (set! rate-count (add1 rate-count)) (fetch "rate-limit"))
                #:initial-delay-seconds 0 #:maximum-delay-seconds 2
                #:on-retry (lambda _ (error 'test "must not retry early")))))
            (check-equal? rate-count 1)
            (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            (define (fetch-file route #:limit [limit 3] #:sha [sha digest]
                                #:validate [validate void] #:progress [progress void]
                                #:cancel [cancel #f])
              (fetch-https-file! (format "https://localhost:~a/~a" port route) dest
                                 #:maximum-bytes limit #:sha256 sha
                                 #:validate validate #:on-progress progress
                                 #:cancel-evt cancel #:trusted-ca-file (p "server.pem")))
            (define file-reports '())
            (check-equal? (fetch-file "artifact" #:progress
                                      (lambda (n) (set! file-reports (cons n file-reports)))) dest)
            (check-equal? (reverse file-reports) '(0 3))
            (check-equal? (file->bytes dest) #"abc")
            (check-equal? (fetch-file "close-delimited") dest)
            (check-equal? (fetch-file "redirect") dest)
            (check-equal? (fetch-file "empty" #:sha #f) dest)
            (check-equal? (file->bytes dest) #"")
            (display-to-file "previous" dest #:exists 'replace)
            (define (file-failure reason)
              (lambda (e)
                (and (exn:fail:waybill:transfer? e)
                     (eq? 'fetch-https-file! (exn:fail:waybill:transfer-operation e))
                     (eq? reason (exn:fail:waybill:transfer-reason e)))))
            (check-exn (file-failure 'byte-limit) (lambda () (fetch-file "artifact" #:limit 2)))
            (check-exn (file-failure 'byte-limit) (lambda () (fetch-file "close-delimited" #:limit 2)))
            (check-exn (file-failure 'digest-mismatch) (lambda () (fetch-file "artifact" #:sha (make-string 64 #\0))))
            (check-exn (file-failure 'validation-rejected)
                       (lambda () (fetch-file "artifact" #:sha #f #:validate (lambda (_) #f))))
            (check-exn (file-failure 'http-status) (lambda () (fetch-file "missing")))
            (check-exn (file-failure 'url-policy) (lambda () (fetch-file "downgrade")))
            (check-exn (file-failure 'cancelled)
                       (lambda () (fetch-file "artifact" #:cancel (semaphore-peek-evt (make-semaphore 1)))))
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before)
            (check-exn #rx"fetch-https-bytes: response exceeds permitted byte limit"
                       (lambda () (fetch "artifact" #:limit 2)))
            (check-exn (lambda (e)
                         (and (exn:fail:waybill:transfer? e)
                              (eq? 'fetch-https-bytes (exn:fail:waybill:transfer-operation e))
                              (eq? 'http-status (exn:fail:waybill:transfer-reason e))
                              (equal? 404 (exn:fail:waybill:transfer-http-status e))
                              (regexp-match? #rx"fetch-https-bytes: unexpected HTTP status: 404"
                                             (exn-message e))))
                       (lambda () (fetch "missing")))
            (check-exn #rx"HTTPS" (lambda () (fetch "downgrade")))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (fetch "artifact" #:ca (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (fetch "artifact" #:host "127.0.0.1")))
            (check-equal? (directory-list root) before)
            (dynamic-wind
              void
              (lambda ()
                (check-exn #rx"fetch-https-bytes: download stalled"
                           (lambda ()
                             (fetch-https-bytes (format "https://localhost:~a/stall-body" port)
                                                #:maximum-bytes 3
                                                #:connect-timeout-seconds 5
                                                #:stall-timeout-seconds 0.5
                                                #:total-timeout-seconds 10
                                                #:trusted-ca-file (p "server.pem")))))
              (lambda () (semaphore-post release-stalled-body)))
            ;; The stall handler must be last: its server connection is
            ;; intentionally held open until this fixture is torn down.
            (check-exn #rx"connection/response header deadline exceeded"
                       (lambda () (bounded-download "stall-headers" 2)))
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before))
          (lambda () (kill-thread worker) (ssl-close listener))))
      (lambda () (delete-directory/files root)))))
