#lang racket/base
(module+ test
  (require rackunit racket/file json
           (prefix-in ed: ed25519)
           waybill waybill/manifest/envelope waybill/manifest/ed25519
           waybill/selection waybill/install/journaled-update
           waybill/install/update)
  ;; Deterministic test-only signing keys. No external endpoint or credentials.
  (define seed (make-bytes 32 11))
  (define public (ed:secret->public seed))
  (define other-public (ed:secret->public (make-bytes 32 12)))
  (define body #"abc")
  (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  (define signature (ed:sign body seed))
  (define (manifest #:id [id "fixture.app"] #:rollout [rollout 100])
    (hasheq 'id id 'channel "stable" 'version "1.1.0"
            'minimum "1.0.0" 'rollout rollout
            'artifacts
            (list (hasheq 'platform "fixture" 'arch "other" 'size 3 'sha256 digest)
                  (hasheq 'platform "fixture" 'arch "x64" 'size 3 'sha256 digest))))
  (define (signed data [signer (lambda (p) (ed:sign p seed))])
    (define out (open-output-bytes))
    (write-signed-envelope (jsexpr->bytes data) "fixture-key" signer out)
    (get-output-bytes out))
  (define (resolve key) (and (equal? key "fixture-key") public))
  (define (selected feed)
    (and (update-eligible? #:application-id "fixture.app"
                           #:feed-application-id (hash-ref feed 'id)
                           #:channel 'stable
                           #:feed-channel (string->symbol (hash-ref feed 'channel))
                           #:current-version "1.0.0"
                           #:version (hash-ref feed 'version)
                           #:minimum-version (hash-ref feed 'minimum)
                           #:rollout-bucket 30 #:rollout (hash-ref feed 'rollout))
         (select-artifact (hash-ref feed 'artifacts)
                          #:platform 'fixture #:architecture 'x64
                          #:artifact-platform (lambda (a) (string->symbol (hash-ref a 'platform)))
                          #:artifact-architecture (lambda (a) (string->symbol (hash-ref a 'arch))))))
  (define root (make-temporary-file "waybill-consumer-flow-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define downloaded (build-path root "candidate"))
      (define installed (build-path root "app"))
      (display-to-file "old" installed)
      (define parsed 0)
      (define (authenticate envelope [resolver resolve])
        (verify-ed25519-envelope
         (open-input-bytes envelope) resolver
         (lambda (bytes)
           (set! parsed (add1 parsed))
           (bytes->jsexpr bytes))))
      (define good (signed (manifest)))
      (check-exn #rx"untrusted" (lambda () (authenticate good (lambda (_) #f))))
      (check-exn #rx"verification failed"
                 (lambda () (authenticate good (lambda (_) other-public))))
      ;; Use a guaranteed different payload rather than relying on JSON key order.
      (define tampered (signed (manifest) (lambda (_) (ed:sign #"wrong bytes" seed))))
      (check-exn #rx"verification failed" (lambda () (authenticate tampered)))
      (check-equal? parsed 0)
      (check-exn #rx"identity mismatch"
                 (lambda () (selected (authenticate (signed (manifest #:id "other.app"))))))
      (check-false (selected (authenticate (signed (manifest #:rollout 30)))))
      (define artifact (selected (authenticate good)))
      (check-equal? (hash-ref artifact 'arch) "x64")
      (define (artifact-valid? p)
        (ed:verify (file->bytes p) signature public))
      (define (receive bytes validator)
        (receive-artifact! (open-input-bytes bytes) downloaded
                           #:size (hash-ref artifact 'size)
                           #:sha256 (hash-ref artifact 'sha256)
                           #:maximum-bytes 3 #:validate validator))
      ;; Reject digest mismatch and artifact signature failure without
      ;; replacing a previously validated candidate or touching installation.
      (display-to-file "previous candidate" downloaded)
      (check-exn #rx"SHA-256" (lambda () (receive #"abd" artifact-valid?)))
      (check-exn #rx"caller rejected"
                 (lambda () (receive body
                                      (lambda (p)
                                        (ed:verify (file->bytes p) signature other-public)))))
      (check-equal? (file->string downloaded) "previous candidate")
      (check-equal? (file->string installed) "old")
      (check-equal? (receive body artifact-valid?) downloaded)
      (define (verify-candidate p)
        (verify-artifact! p (hash-ref artifact 'size) (hash-ref artifact 'sha256)
                          #:validate artifact-valid?)
        #t)
      (define (approve . _) #t)
      (define (reject . _) #f)
      (define (apply-update health restart)
        (apply-journaled-file-update! downloaded installed
          #:stop approve #:check verify-candidate #:health-check health #:restart restart))
      (define (phase? phase)
        (lambda (e)
          (and (exn:fail:update? e) (eq? phase (exn:fail:update-phase e)))))
      (check-exn (phase? 'install) (lambda () (apply-update reject approve)))
      (check-equal? (file->string installed) "old")
      (check-equal? (pending-update-phase installed) '(file . install))
      (check-equal?
       (recover-journaled-update! installed #:quiesce approve
         #:reconcile (lambda (p phase result)
                       (and (eq? phase 'install) (equal? (file->string p) "old"))))
       'reconciled)
      (check-exn (phase? 'restart) (lambda () (apply-update verify-candidate reject)))
      (check-equal? (file->bytes installed) body)
      (check-equal? (pending-update-phase installed) '(file . restart))
      (check-equal?
       (recover-journaled-update! installed #:quiesce approve
         #:reconcile (lambda (p phase result)
                       (and (eq? phase 'restart) (verify-candidate p))))
       'reconciled)
      (check-false (pending-update-phase installed))
      (check-equal? (apply-update verify-candidate approve) installed)
      (check-false (pending-update-phase installed))
      (check-equal? (file->bytes downloaded) body)
      (check-equal? (file->bytes installed) body))
    (lambda () (delete-directory/files root))))
