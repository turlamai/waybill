#lang racket/base
(require racket/list racket/system)
(provide inspect-build-environment)

;; Match the executable alternatives used by the native adapters. Never
;; invoke a discovered executable, and never serialize its local path.
(define (aliases tool)
  (cond [(equal? tool "wix") '("wix" "wix.exe")]
        [(equal? tool "MakeAppx") '("MakeAppx.exe" "makeappx")]
        [else (list tool)]))

(define (inspect-build-environment specs #:find [find find-executable-path])
  (define cache (make-hash))
  (define (found? tool)
    (hash-ref! cache tool
               (lambda ()
                 (for/or ([name (in-list (aliases tool))])
                   (and (find name) #t)))))
  (define (variant name tools)
    (define missing (filter (lambda (tool) (not (found? tool))) tools))
    (hasheq 'name name 'required_tools tools 'missing_tools missing
            'status (if (null? missing) "tools-found" "missing-tools")))
  (define builders
    (for/list ([spec (in-list specs)]
               #:when (hash-ref spec 'requires_native_tools #f))
      (define by-format (hash-ref spec 'tools_by_format #f))
      (define base (hash-ref spec 'tools '()))
      (define optional (hash-ref spec 'optional_arguments '()))
      (define extra (hash-ref spec 'optional_tools #hasheq()))
      (define variants
        (cond
          [by-format
           (for/list ([format (in-list (hash-ref (hash-ref spec 'choices) 'FORMAT))])
             (variant format (hash-ref by-format (string->symbol format))))]
          [(equal? (hash-ref spec 'name) "build-dmg")
           (cons (variant "srcfolder" base)
                 (for/list ([option (in-list optional)])
                   (variant option
                            (remove-duplicates
                             (append base (hash-ref extra (string->symbol option) '()))))))]
          [else (list (variant "default" base))]))
      (hasheq 'command (hash-ref spec 'name) 'variants variants)))
  ;; Keep signing tools separate from builders. Do not inspect certificate
  ;; stores, keyrings, profiles, or credential state.
  (define signers
    (for/list ([spec (in-list specs)]
               #:when (hash-has-key? spec 'native_tools))
      (hash-set (variant "default" (hash-ref spec 'native_tools))
                'command (hash-ref spec 'name))))
  (hasheq 'command "doctor" 'probe "executable-lookup"
          'host (hasheq 'os (symbol->string (system-type 'os))
                        'architecture (symbol->string (system-type 'arch))
                        'racket_version (version))
          'tools (for/hasheq ([(tool available) (in-hash cache)])
                   (values (string->symbol tool) available))
          'builders builders 'signers signers))
