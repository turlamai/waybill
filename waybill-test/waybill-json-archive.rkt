#lang racket/base
(module+ test
  (require rackunit json racket/file racket/port racket/system
           waybill-cli/commands)
  (define root (make-temporary-file "waybill-json-archive-~a" 'directory))
  (define (call args #:mode [mode "--json"] #:input [input #""])
    (define out (open-output-bytes))
    (define err (open-output-bytes))
    (define status
      (parameterize ([current-input-port (open-input-bytes input)]
                     [current-output-port out] [current-error-port err])
        (run-cli (list->vector (cons mode args)))))
    (check-equal? (get-output-bytes err) #"")
    (define in (open-input-bytes (get-output-bytes out)))
    (define value (read-json in))
    (check-true (eof-object? (read-json in)))
    (check-equal? (hash-ref value 'schema_version) 1)
    (check-equal? (hash-ref value 'ok) (= status 0))
    (values status value))
  (define (reject args status code)
    (define-values (actual result) (call args))
    (check-equal? actual status)
    (check-equal? (hash-ref (hash-ref result 'error) 'code) code))
  (dynamic-wind
    void
    (lambda ()
      (define source (build-path root "payload with spaces"))
      (make-directory source)
      (display-to-file "abc" (build-path source "file.txt"))
      (define dest (build-path root "artifact.tar.gz"))
      (display-to-file "previous" dest)
      (define (args format layout [target dest] [payload source])
        (list "build-archive" (path->string payload) (path->string target)
              format layout))
      (reject (args "rar" "contents") 2 "invalid-request")
      (reject (args "tar.gz" "bad") 2 "invalid-request")
      (reject '("build-archive") 2 "invalid-request")
      (reject (args "tar.gz" "contents" dest (build-path root "missing"))
              4 "operational-failure")
      (reject (args "tar.gz" "contents" (build-path source "inside.tar.gz"))
              4 "operational-failure")
      (check-equal? (file->bytes dest) #"previous")
      (check-false (file-exists? (build-path source "inside.tar.gz")))
      ;; Real archive creation/extraction only where the native tar is
      ;; installed. Invalid argument/cleanup tests above always execute.
      (define tar (find-executable-path "tar"))
      (when tar
        (define-values (status result) (call (args "tar.gz" "contents")))
        (check-equal? status 0)
        (check-equal? (hash-ref result 'result)
                      (hasheq 'command "build-archive" 'built #t
                              'format "tar.gz" 'layout "contents"))
        (define unpacked (build-path root "unpacked"))
        (make-directory unpacked)
        (parameterize ([current-directory unpacked])
          (check-true (system* tar "-xzf" dest)))
        (check-equal? (file->bytes (build-path unpacked "file.txt")) #"abc")
        (define request
          (jsexpr->bytes (hasheq 'schema_version 1 'command "build-archive"
                                 'args (cdr (args "tar.gz" "directory")))))
        (define-values (event-status event-result)
          (call '("request") #:mode "--json-events" #:input request))
        (check-equal? event-status 0)
        (check-equal? (hash-ref event-result 'event) "result")
        (check-equal? (hash-ref (hash-ref event-result 'result) 'layout) "directory")
        (parameterize ([current-directory unpacked])
          (check-true (system* tar "-xzf" dest)))
        (check-equal? (file->bytes (build-path unpacked "payload with spaces" "file.txt")) #"abc"))
      (check-false
       (for/or ([entry (in-list (directory-list root))])
         (regexp-match? #rx"^waybill-archive-" (path->string entry)))))
    (lambda () (delete-directory/files root))))
