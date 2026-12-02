#lang racket/base
(require racket/string)
(provide rivet-deb-package-name rivet-rpm-package-name
         glaze-package-name glaze-package-version
         deb-architecture rpm-architecture appimage-architecture)

;; Compatibility functions extracted from Rivet and Glaze (MIT).
;; Existing package names must not change during migration.
(define (rivet-deb-package-name name)
  (define folded (regexp-replace* #px"[^a-z0-9+.-]" (string-downcase name) "-"))
  (if (regexp-match? #px"^[a-z0-9]" folded) folded (string-append "app-" folded)))

(define (rivet-rpm-package-name name)
  (regexp-replace* #px"[^a-zA-Z0-9._+-]" name "-"))

(define (glaze-package-name app-name)
  (define lowered (string-downcase app-name))
  (define cleaned
    (regexp-replace* #rx"-*$"
                     (regexp-replace* #rx"^-*"
                                      (apply string-append
                                             (for/list ([c (in-string lowered)])
                                               (if (or (char<=? #\a c #\z)
                                                       (char<=? #\0 c #\9)
                                                       (memq c '(#\. #\+ #\-)))
                                                   (string c)
                                                   "-")))
                                      "")
                     ""))
  (if (non-empty-string? cleaned) cleaned "app"))

;; rpm Version fields reject dashes.
;; Debian and rpm compare a prerelease after the release when it is written
;; "1.0.0.beta" (that is newer than 1.0.0); "~" is the ordering marker that
;; places it before. Map the SemVer prerelease separator to "~" and replace
;; any other punctuation, so installing stable over a beta is an upgrade.
(define (glaze-package-version version)
  (define seen-prerelease? #f)
  (define cleaned
    (apply string-append
           (for/list ([c (in-string version)])
             (cond
               [(or (char-alphabetic? c) (char-numeric? c)) (string c)]
               [(memq c '(#\. #\+)) (string c)]
               [(char=? c #\-)
                (if seen-prerelease?
                    "."
                    (begin
                      (set! seen-prerelease? #t)
                      "~"))]
               [else "."]))))
  (if (non-empty-string? cleaned) cleaned "0.0.0"))

;; Explicit target architectures support cross-packaging. Unknown machine
;; architectures must not silently produce a mislabeled native package.
(define (deb-architecture [arch (system-type 'arch)])
  (case arch
    [(x86_64 amd64) "amd64"]
    [(aarch64 arm64) "arm64"]
    [else (raise-argument-error 'deb-architecture "supported native target architecture" arch)]))

(define (rpm-architecture [arch (system-type 'arch)])
  (case arch
    [(x86_64 amd64) "x86_64"]
    [(aarch64 arm64) "aarch64"]
    [else (raise-argument-error 'rpm-architecture "supported native target architecture" arch)]))

(define (appimage-architecture [arch (system-type 'arch)])
  (rpm-architecture arch))
