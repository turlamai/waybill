#lang racket/base

(require keel/semver)
(provide update-eligible? select-artifact installer-matches-kind? valid-install-kind?)

;; Call only after authenticating the feed. No trust or product policy
;; is inferred here. Preserve the existing framework evaluation order.
(define (update-eligible? #:application-id application-id
                          #:feed-application-id feed-application-id
                          #:channel channel #:feed-channel feed-channel
                          #:current-version current-version
                          #:version version #:minimum-version minimum-version
                          #:rollout-bucket bucket #:rollout rollout)
  (unless (string=? application-id feed-application-id)
    (error 'select-update "update manifest application identity mismatch"))
  (and (eq? channel feed-channel)
       (semver>? version current-version)
       (not (semver<? current-version minimum-version))
       (< bucket rollout)))

(define (valid-install-kind? kind)
  (or (not kind)
      (and (memq kind '(portable targz msi appimage package-manager)) #t)))

(define (installer-matches-kind? installer kind)
  (unless (valid-install-kind? kind)
    (raise-argument-error 'installer-matches-kind?
                          "(or/c #f 'portable 'targz 'msi 'appimage 'package-manager)"
                          kind))
  (or (not kind)
      (case kind
        [(portable) (and (memq installer '(zip targz)) #t)]
        [(targz msi appimage) (eq? installer kind)]
        [(package-manager) (and (memq installer '(deb rpm)) #t)])))

;; Accessors keep legacy Rivet and Glaze artifact structs outside Waybill.
;; Extra matching is explicitly supplied for component and install flavor.
;; Preserve feed order rather than silently ranking eligible artifacts.
(define (select-artifact artifacts
                         #:platform platform #:architecture architecture
                         #:artifact-platform artifact-platform
                         #:artifact-architecture artifact-architecture
                         #:accept? [accept? (lambda (_) #t)])
  (for/first ([artifact (in-list artifacts)]
              #:when (and (eq? (artifact-platform artifact) platform)
                          (eq? (artifact-architecture artifact) architecture)
                          (accept? artifact)))
    artifact))
