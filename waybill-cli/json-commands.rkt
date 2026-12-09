#lang racket/base

(require json racket/match racket/list racket/port waybill waybill/packaging/archive
         "native-commands.rkt" "doctor.rkt" "signature-commands.rkt"
         "lifecycle-commands.rkt" "install-probe.rkt" waybill/install/tree-integrity)
(provide run-json-cli)

(define schema-version 1)
(define maximum-request-bytes 65536)
(struct exn:fail:request exn:fail () #:transparent)
(define (invalid-request)
  (raise (exn:fail:request "invalid JSON CLI request" (current-continuation-marks))))

;; Describe only implemented machine-mode commands, not human-only builders.
(define archive-formats '("zip" "tar.gz" "tar.xz" "tar.bz2"))
(define archive-layouts '("directory" "contents"))
(define command-specs
  (append
   (list
   (hasheq 'name "capabilities" 'arguments '() 'mutates_files #f)
   (hasheq 'name "verify" 'arguments '("FILE" "SIZE" "SHA256") 'mutates_files #f)
   (hasheq 'name "download"
           'arguments '("HTTPS_URL" "FILE" "SIZE" "SHA256" "MAX_BYTES")
           'optional_arguments '("--ca-file" "PEM_FILE") 'mutates_files #t)
   (hasheq 'name "build-archive"
           'arguments '("ROOT" "DESTINATION" "FORMAT" "LAYOUT")
           'choices (hasheq 'FORMAT archive-formats 'LAYOUT archive-layouts)
           'tools_by_format (hasheq 'zip '("zip") 'tar.gz '("tar")
                                    'tar.xz '("tar") 'tar.bz2 '("tar"))
           'mutates_files #t 'requires_native_tools #t
           'trusted_inputs_required #t))
   native-command-specs
   (list (hasheq 'name "doctor" 'arguments '() 'mutates_files #f))
   signature-command-specs lifecycle-command-specs
   (list (hasheq 'name "verify-directory"
                 'arguments '("ROOT" "SHA256" "MAX_BYTES")
                 'profile tree-integrity-profile
                 'maximum_entries tree-integrity-maximum-entries
                 'mutates_files #f 'authenticated_metadata_required #t))))

(define (capabilities)
  (hasheq 'protocol "waybill-cli"
          'schema_version schema-version
          'commands command-specs
          'output_modes '("json" "json-events")
          'request_maximum_bytes maximum-request-bytes
          'exit_codes (hasheq 'success 0 'invalid_request 2
                              'transfer_failure 3 'operational_failure 4)))

(define (size-value value)
  (unless (regexp-match? #px"^[0-9]+$" value) (invalid-request))
  (define n (string->number value))
  (unless (exact-nonnegative-integer? n) (invalid-request))
  n)

(define (digest-value value)
  (unless (regexp-match? #px"^[0-9a-fA-F]{64}$" value) (invalid-request))
  value)

(define (read-request)
  ;; Read through EOF or one byte beyond the cap. The caller closes stdin.
  (define raw (read-bytes (add1 maximum-request-bytes) (current-input-port)))
  (unless (and (bytes? raw) (<= (bytes-length raw) maximum-request-bytes))
    (invalid-request))
  (define in (open-input-bytes raw))
  (define value
    (with-handlers ([exn:fail? (lambda (_) (invalid-request))])
      (define first (read-json in))
      (unless (eof-object? (read-json in)) (invalid-request))
      first))
  (unless (and (hash? value)
               (= (hash-count value) 3)
               (equal? (hash-ref value 'schema_version #f) schema-version)
               (string? (hash-ref value 'command #f))
               (list? (hash-ref value 'args #f))
               (andmap string? (hash-ref value 'args)))
    (invalid-request))
  (cons (hash-ref value 'command) (hash-ref value 'args)))

(define (perform-download progress url path size digest maximum [ca #f])
  (define bytes (size-value size))
  (define limit (size-value maximum))
  (define sha (digest-value digest))
  (unless (<= bytes limit) (invalid-request))
  (download-artifact! url path #:size bytes #:sha256 sha #:maximum-bytes limit
                      #:connect-timeout-seconds 10 #:stall-timeout-seconds 60
                      #:total-timeout-seconds 1800 #:trusted-ca-file ca
                      #:on-progress
                      (if progress (lambda (received) (progress received bytes)) void)
                      #:progress-every
                      (and progress (max 65536 (quotient (+ bytes 99) 100))))
  (hasheq 'command "download" 'verified #t 'size bytes))

(define (dispatch args progress)
  (match args
    [(list "capabilities") (capabilities)]
    [(list "doctor") (inspect-build-environment command-specs)]
    [(list "verify-directory" root digest maximum)
     (define expected (digest-value digest))
     (define limit (size-value maximum))
     (verify-directory-tree! root expected #:maximum-bytes limit)
     (hasheq 'command "verify-directory" 'verified #t
             'profile tree-integrity-profile)]
    [(list "verify" path size digest)
     (define bytes (size-value size))
     (verify-artifact! path bytes (digest-value digest))
     (hasheq 'command "verify" 'verified #t 'size bytes)]
    [(list "download" url path size digest maximum)
     (perform-download progress url path size digest maximum)]
    [(list "download" url path size digest maximum "--ca-file" ca)
     (perform-download progress url path size digest maximum ca)]
    [(list "build-archive" root destination format layout)
     (unless (and (member format archive-formats)
                  (member layout archive-layouts))
       (invalid-request))
     (build-archive! root destination #:format (string->symbol format)
                     #:layout (string->symbol layout))
     ;; No further I/O after publication; don't turn a committed build
     ;; into an error by hashing or inspecting its destination afterward.
     (hasheq 'command "build-archive" 'built #t
             'format format 'layout layout)]
    [_ (or (dispatch-lifecycle-command args invalid-request size-value digest-value)
           (dispatch-signature-command args invalid-request size-value)
           (dispatch-native-command args invalid-request)
           (invalid-request))]))

(define (transfer-details e)
  (define delay (exn:fail:waybill:transfer-retry-after e))
  (hasheq 'code (symbol->string (exn:fail:waybill:transfer-reason e))
          'operation (symbol->string (exn:fail:waybill:transfer-operation e))
          'http_status (or (exn:fail:waybill:transfer-http-status e) 'null)
          'retry_after (cond [(eq? delay 'invalid) "invalid"] [else (or delay 'null)])
          'retryable (retryable-transfer-failure? e)))

(define (compute-result args progress)
  ;; Never include arbitrary exception messages, URLs, local paths or
  ;; native diagnostics in the result. Do not catch thread breaks.
  (define-values (ok key payload status)
    (with-handlers
        ([exn:fail:request?
          (lambda (_) (values #f 'error (hasheq 'code "invalid-request") 2))]
         [exn:fail:waybill:transfer?
          (lambda (e) (values #f 'error (transfer-details e) 3))]
         [exn:fail:health-probe?
          (lambda (_) (values #f 'error (hasheq 'code "health-probe-failed") 4))]
         [exn:fail:tree-integrity?
          (lambda (e) (values #f 'error
                              (hasheq 'code (symbol->string (exn:fail:tree-integrity-reason e))) 3))]
         [exn:fail:envelope-rejected?
          (lambda (_) (values #f 'error (hasheq 'code "envelope-rejected") 3))]
         [exn:fail?
          (lambda (_) (values #f 'error (hasheq 'code "operational-failure") 4))])
      ;; Keep incidental output (including archive tool diagnostics) out
      ;; of the protocol. This mode exposes no caller-defined callbacks.
      (define result
        (parameterize ([current-output-port (open-output-nowhere)]
                       [current-error-port (open-output-nowhere)])
          (dispatch (if (equal? args '("request")) (read-request) args) progress)))
      (values #t 'result result 0)))
  (values (hasheq 'schema_version schema-version 'ok ok key payload) status))

(define (emit-record record)
  (write-json record)
  (newline)
  (flush-output))

;; Progress callbacks run in the network worker. Hand records to the
;; invoking thread via a synchronous channel so cancellation cannot kill
;; the stdout writer mid-record or leave an unbounded progress queue.
(define (run-event-cli args)
  (define owner (make-custodian))
  (define messages (make-channel))
  (dynamic-wind
    void
    (lambda ()
      (define worker
        (parameterize ([current-custodian owner])
          (thread
           (lambda ()
             (define-values (record status)
               (compute-result
                args
                (lambda (received expected)
                  (channel-put messages
                               (list 'progress
                                     (hasheq 'schema_version schema-version
                                             'event "download-progress"
                                             'bytes_received received
                                             'expected_bytes expected))))))
             (channel-put messages
                          (list 'result (hash-set record 'event "result") status))))))
      (let loop ()
        (match (sync/enable-break messages (thread-dead-evt worker))
          [(list 'progress record)
           (emit-record record)
           (loop)]
          [(list 'result record status)
           (emit-record record)
           status]
          [_ (error 'waybill "event worker terminated without a result")])))
    (lambda ()
      (parameterize-break #f (custodian-shutdown-all owner)))))

(define (run-json-cli args #:events? [events? #f])
  (if events?
      (run-event-cli args)
      (let-values ([(record status) (compute-result args #f)])
        (emit-record record)
        status)))
