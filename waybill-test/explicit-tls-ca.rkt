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
        (define worker
          (thread
           (lambda ()
             (let loop ()
               (with-handlers ([exn:fail? void])
                 (define-values (in out) (ssl-accept listener))
                 (dynamic-wind
                   void
                   (lambda ()
                     (let read-headers ()
                       (define line (read-bytes-line in 'any))
                       (unless (or (eof-object? line) (equal? line #"")) (read-headers)))
                     (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)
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
            (check-equal? (file->bytes dest) #"abc"))
          (lambda () (kill-thread worker) (ssl-close listener))))
      (lambda () (delete-directory/files root)))))
