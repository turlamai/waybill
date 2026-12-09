#lang racket/base
(module+ test
  (require rackunit json racket/file racket/port racket/list waybill-cli/commands)
  (define root (make-temporary-file "waybill-json-cli-~a" 'directory))
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define (call args [input #""])
    (define out (open-output-bytes))
    (define err (open-output-bytes))
    (define status
      (parameterize ([current-input-port (open-input-bytes input)]
                     [current-output-port out] [current-error-port err])
        (run-cli (list->vector (cons "--json" args)))))
    (define data (open-input-bytes (get-output-bytes out)))
    (define response (read-json data))
    (check-true (eof-object? (read-json data)))
    (check-equal? (get-output-bytes err) #"")
    (check-equal? (hash-ref response 'schema_version) 1)
    (check-equal? (hash-ref response 'ok) (= status 0))
    (values status (hash-ref response (if (= status 0) 'result 'error))))
  (define (failure args status code [input #""])
    (define-values (actual payload) (call args input))
    (check-equal? actual status)
    (check-equal? (hash-ref payload 'code) code)
    payload)
  (dynamic-wind
    void
    (lambda ()
      (define dest (build-path root "artifact"))
      (display-to-file "abc" dest)
      (define file (path->string dest))
      (define-values (status caps) (call '("capabilities")))
      (check-equal? status 0)
      (check-equal? (map (lambda (c) (hash-ref c 'name)) (hash-ref caps 'commands))
                    '("capabilities" "verify" "download" "build-archive"
                      "build-deb" "build-rpm" "build-appimage" "build-flatpak"
                      "build-snap" "build-pacman" "build-msi" "build-nsis"
                      "build-msix" "build-msix-bundle" "build-dmg" "build-pkg" "doctor"
                      "verify-envelope" "sign-gpg" "sign-authenticode" "sign-notarize-dmg"
                      "install-file" "uninstall-file" "update-status" "recover-file"
                      "install-directory" "uninstall-directory" "recover-directory"
                      "verify-directory"))
      (define archive-cap (list-ref (hash-ref caps 'commands) 3))
      (check-true (hash-ref archive-cap 'requires_native_tools))
      (check-true (hash-ref archive-cap 'trusted_inputs_required))
      (check-true (hash-ref archive-cap 'mutates_files))
      (check-equal? (hash-ref (hash-ref archive-cap 'choices) 'FORMAT)
                    '("zip" "tar.gz" "tar.xz" "tar.bz2"))
      (check-equal? (hash-ref (hash-ref archive-cap 'choices) 'LAYOUT)
                    '("directory" "contents"))
      (define-values (doctor-status doctor) (call '("doctor")))
      (check-equal? doctor-status 0)
      (check-equal? (hash-ref doctor 'command) "doctor")
      (check-equal? (hash-ref doctor 'probe) "executable-lookup")
      (check-equal? (length (hash-ref doctor 'builders)) 13)
      (failure '("doctor" "extra") 2 "invalid-request")
      (define-values (verified result) (call (list "verify" file "3" digest)))
      (check-equal? verified 0)
      (check-true (hash-ref result 'verified))
      (check-equal? (hash-ref result 'size) 3)
      (define mismatch (failure (list "verify" file "3" (make-string 64 #\0))
                                3 "digest-mismatch"))
      (check-equal? (hash-ref mismatch 'operation) "verify-artifact!")
      (check-equal? (hash-ref mismatch 'http_status) 'null)
      (check-equal? (hash-ref mismatch 'retry_after) 'null)
      (check-false (hash-ref mismatch 'retryable))
      (failure (list "verify" file "-1" digest) 2 "invalid-request")
      (failure (list "verify" file "3" "bad") 2 "invalid-request")
      (failure (list "verify" (path->string (build-path root "missing")) "3" digest)
               4 "operational-failure")
      (failure (list "download" "http://example.invalid/secret?token=secret" file "3" digest "3")
               3 "url-policy")
      (for ([spec (in-list (take (list-tail (hash-ref caps 'commands) 4) 12))])
        (check-true (hash-ref spec 'mutates_files))
        (check-true (hash-ref spec 'requires_native_tools))
        (check-true (hash-ref spec 'trusted_inputs_required))
        (check-true (pair? (hash-ref spec 'tools)))
        (failure (list (hash-ref spec 'name)) 2 "invalid-request"))
      (failure '("download") 2 "invalid-request")
      (failure (list "download" "https://example.invalid/a" file "3" digest "2")
               2 "invalid-request")
      (define request
        (jsexpr->bytes (hasheq 'schema_version 1 'command "verify"
                               'args (list file "3" digest))))
      (define-values (request-status request-result) (call '("request") request))
      (check-equal? request-status 0)
      (check-equal? request-result result)
      (for ([bad (in-list (list #"" #"not json" #"{}"
                                #"{\"schema_version\":2,\"command\":\"capabilities\",\"args\":[]}"
                                #"{\"schema_version\":1,\"command\":\"request\",\"args\":[]}"
                                #"{\"schema_version\":1,\"command\":\"capabilities\",\"args\":[],\"extra\":0}"
                                #"{\"schema_version\":1,\"command\":\"verify\",\"args\":[1]}"
                                (bytes-append request #" {}")
                                (make-bytes 65537 32)))])
        (failure '("request") 2 "invalid-request" bad))
      (check-equal? (file->bytes dest) #"abc")
      (check-equal? (directory-list root) (list (string->path "artifact"))))
    (lambda () (delete-directory/files root))))
