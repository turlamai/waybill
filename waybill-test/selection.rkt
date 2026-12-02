#lang racket/base
(module+ test
  (require rackunit waybill/selection)
  (define (eligible #:id [id "app"] #:channel [channel 'stable]
                    #:current [current "1.2.0"] #:version [version "1.3.0"]
                    #:minimum [minimum "1.0.0"] #:bucket [bucket 49]
                    #:rollout [rollout 50])
    (update-eligible? #:application-id "app" #:feed-application-id id
                      #:channel 'stable #:feed-channel channel
                      #:current-version current #:version version
                      #:minimum-version minimum
                      #:rollout-bucket bucket #:rollout rollout))
  (check-true (eligible))
  (check-exn #rx"identity mismatch" (lambda () (eligible #:id "other" #:channel 'beta)))
  (check-false (eligible #:channel 'beta))
  (check-false (eligible #:version "1.2.0"))
  (check-false (eligible #:version "1.1.0"))
  (check-false (eligible #:minimum "1.2.1"))
  (check-true (eligible #:minimum "1.2.0"))
  (check-false (eligible #:bucket 50))
  (check-false (eligible #:bucket 0 #:rollout 0))
  (check-true (eligible #:bucket 99 #:rollout 100))
  (struct artifact (platform arch component installer) #:transparent)
  (define a (artifact 'linux 'arm64 'app 'deb))
  (define b (artifact 'linux 'x64 'runtime 'rpm))
  (define c (artifact 'linux 'x64 'app 'targz))
  (define d (artifact 'linux 'x64 'app 'zip))
  (define (choose accept?)
    (select-artifact (list a b c d) #:platform 'linux #:architecture 'x64
                     #:artifact-platform artifact-platform
                     #:artifact-architecture artifact-arch #:accept? accept?))
  (check-eq? (choose (lambda (_) #t)) b)
  (check-eq? (choose (lambda (x) (and (eq? 'app (artifact-component x))
                                      (installer-matches-kind? (artifact-installer x) 'portable)))) c)
  (check-false (choose (lambda (_) #f)))
  (check-true (installer-matches-kind? 'deb 'package-manager))
  (check-true (installer-matches-kind? 'rpm 'package-manager))
  (check-false (installer-matches-kind? 'zip 'package-manager))
  (check-true (installer-matches-kind? 'msi 'msi))
  (check-false (installer-matches-kind? 'zip 'targz))
  (check-true (installer-matches-kind? 'anything #f))
  (check-exn exn:fail:contract? (lambda () (installer-matches-kind? 'zip 'unknown))))
