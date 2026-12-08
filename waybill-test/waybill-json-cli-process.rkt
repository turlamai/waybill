#lang racket/base
(module+ test
  (require rackunit json racket/file racket/port racket/system)
  ;; Exercise the installed raco command, not just the library dispatcher.
  ;; File-backed stdio avoids pipe backpressure and platform shell quoting.
  (define raco (or (find-executable-path "raco")
                   (find-executable-path "raco.exe")
                   (error 'waybill-json-cli-process "raco executable not found")))
  (define root (make-temporary-file "waybill CLI process ~a" 'directory))
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define input-path (build-path root "stdin.json"))
  (define output-path (build-path root "stdout.json"))
  (define error-path (build-path root "stderr.txt"))
  (define (invoke args [input #""])
    (call-with-output-file input-path
      (lambda (out) (write-bytes input out))
      #:exists 'truncate/replace #:mode 'binary)
    (define status
      (call-with-input-file input-path
        (lambda (in)
          (call-with-output-file output-path
            (lambda (out)
              (call-with-output-file error-path
                (lambda (err)
                  (parameterize ([current-input-port in]
                                 [current-output-port out]
                                 [current-error-port err])
                    (apply system*/exit-code raco "waybill" "--json" args)))
                #:exists 'truncate/replace #:mode 'binary))
            #:exists 'truncate/replace #:mode 'binary))
        #:mode 'binary))
    (define raw (file->bytes output-path))
    (check-equal? (file->bytes error-path) #"")
    (check-true (positive? (bytes-length raw)))
    (when (positive? (bytes-length raw))
      (check-equal? (bytes-ref raw (sub1 (bytes-length raw))) 10))
    (define response-port (open-input-bytes raw))
    (define response (read-json response-port))
    (check-true (eof-object? (read-json response-port)))
    (check-equal? (hash-ref response 'schema_version) 1)
    (check-equal? (hash-ref response 'ok) (= status 0))
    (values status response))
  (define (expect-failure args expected-status expected-code [input #""])
    (define-values (status response) (invoke args input))
    (check-equal? status expected-status)
    (check-false (hash-ref response 'ok))
    (check-false (hash-has-key? response 'result))
    (check-equal? (hash-ref (hash-ref response 'error) 'code) expected-code))
  (dynamic-wind
    void
    (lambda ()
      (define artifact (build-path root "verified artifact.bin"))
      (call-with-output-file artifact
        (lambda (out) (write-bytes #"abc" out))
        #:mode 'binary)
      (define file (path->string artifact))
      (define-values (status capabilities) (invoke '("capabilities")))
      (check-equal? status 0)
      (check-equal? (hash-ref (hash-ref capabilities 'result) 'protocol)
                    "waybill-cli")
      (define args (list file "3" digest))
      (define-values (verify-status verified) (invoke (cons "verify" args)))
      (check-equal? verify-status 0)
      (check-true (hash-ref (hash-ref verified 'result) 'verified))
      (define request (jsexpr->bytes
                       (hasheq 'schema_version 1 'command "verify" 'args args)))
      (define-values (request-status via-stdin) (invoke '("request") request))
      (check-equal? request-status 0)
      (check-equal? via-stdin verified)
      (expect-failure '("request") 2 "invalid-request" #"{invalid}")
      (expect-failure (list "verify" file "3" (make-string 64 #\0))
                      3 "digest-mismatch")
      (expect-failure (list "verify" (path->string (build-path root "missing")) "3" digest)
                      4 "operational-failure")
      (check-equal? (file->bytes artifact) #"abc"))
    (lambda () (delete-directory/files root))))
