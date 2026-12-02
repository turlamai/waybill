#lang info

(define name "waybill")
(define collection 'multi)
(define version "0.0")
(define pkg-desc "Shared update artifact download and verification for Racket applications")
(define pkg-authors '(turlamai))
(define license 'MIT)
(define deps '(["base" #:version "9.0"] "net-lib" ["ed25519" #:version "0.1"]))
(define build-deps '("scribble-lib" "racket-doc" "rackunit-lib"))
