#lang racket/base
(require racket/file racket/path racket/string racket/system)
(provide sign-notarize-dmg!)

;; Only publish a DMG after every production signing step succeeds.
;; Developer ID and preconfigured keychain profile are supplied by caller.
(define (sign-notarize-dmg! source destination
                            #:identity identity #:notary-profile profile
                            #:codesign [codesign (find-executable-path "codesign")]
                            #:xcrun [xcrun (find-executable-path "xcrun")]
                            #:run [run system*])
  (unless (and (string? identity)
               (not (member (string-trim identity) '("" "-"))))
    (error 'sign-notarize-dmg! "production signing identity is required"))
  (unless (and (string? profile) (not (string=? (string-trim profile) "")))
    (error 'sign-notarize-dmg! "notary keychain profile is required"))
  (unless (and (file-exists? source) (not (link-exists? source)))
    (raise-argument-error 'sign-notarize-dmg! "existing regular DMG file" source))
  (unless (and codesign xcrun)
    (error 'sign-notarize-dmg! "codesign and xcrun are required"))
  (define target (path->complete-path destination))
  (make-parent-directory* target)
  (define scratch #f)
  (define (step label tool . args)
    (unless (apply run tool args)
      (error 'sign-notarize-dmg! "~a failed" label)))
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-notary-~a" 'directory (path-only target))))
      (define staged (build-path scratch "package.dmg"))
      (copy-file source staged)
      (define path (path->string staged))
      (step "codesign" codesign "--force" "--timestamp" "--sign" identity path)
      (step "signature verification" codesign "--verify" "--strict" path)
      (step "notarization" xcrun "notarytool" "submit" path
            "--keychain-profile" profile "--wait")
      (step "stapling" xcrun "stapler" "staple" path)
      (step "staple verification" xcrun "stapler" "validate" path)
      (step "final signature verification" codesign "--verify" "--strict" path)
      (unless (and (file-exists? staged) (not (link-exists? staged))
                   (positive? (file-size staged)))
        (error 'sign-notarize-dmg! "signed DMG is missing or empty"))
      (rename-file-or-directory staged target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and scratch (directory-exists? scratch))
          (delete-directory/files scratch))))))
