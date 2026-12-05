#lang racket/base
(require racket/file racket/path racket/system racket/string racket/port)
(provide build-dmg!)

;; The caller supplies a prepared application bundle and its volume name.
;; ditto preserves macOS bundle symlinks and metadata; no signing is performed.
(define (build-dmg! app destination
                    #:volume-name volume-name
                    #:ditto [ditto (find-executable-path "ditto")]
                    #:hdiutil [hdiutil (find-executable-path "hdiutil")]
                    #:strategy [strategy 'srcfolder]
                    #:du [du (find-executable-path "du")]
                    #:sleep [pause sleep]
                    #:run [run system*])
  (unless (memq strategy '(srcfolder sized))
    (raise-argument-error 'build-dmg! "(or/c 'srcfolder 'sized)" strategy))
  (when (and (eq? strategy 'sized) (not du))
    (error 'build-dmg! "du is required for explicitly sized images"))
  (define source (simplify-path (path->complete-path app)))
  (define target (simplify-path (path->complete-path destination)))
  (define name (file-name-from-path source))
  (unless (and (directory-exists? source) name
               (string-suffix? (path->string name) ".app"))
    (raise-argument-error 'build-dmg! "prepared .app directory" app))
  (unless (and (string? volume-name) (positive? (string-length volume-name)))
    (raise-argument-error 'build-dmg! "nonempty volume name" volume-name))
  (unless (and ditto hdiutil) (error 'build-dmg! "ditto and hdiutil are required"))
  (define relative (find-relative-path source target))
  (unless (and (relative-path? relative)
               (pair? (explode-path relative))
               (eq? (car (explode-path relative)) 'up))
    (error 'build-dmg! "output must be outside the application bundle"))
  (make-parent-directory* target)
  (define scratch #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! scratch (make-temporary-file "waybill-dmg-~a" 'directory (path-only target))))
      (define root (build-path scratch "volume"))
      (make-directory root)
      (define copied (build-path root name))
      (unless (and (run ditto (path->string source) (path->string copied))
                   (directory-exists? copied))
        (error 'build-dmg! "ditto failed to stage application bundle"))
      (make-file-or-directory-link "/Applications" (build-path root "Applications"))
      (define output (build-path scratch "package.dmg"))
      (case strategy
        [(srcfolder)
         (unless (run hdiutil "create" "-fs" "HFS+" "-format" "UDZO"
                      "-volname" volume-name "-srcfolder" (path->string root)
                      (path->string output))
           (error 'build-dmg! "hdiutil create failed"))]
        [(sized)
         (build-sized-image! root scratch output volume-name ditto hdiutil du run pause)])
      (unless (and (file-exists? output) (not (link-exists? output))
                   (positive? (file-size output)))
        (error 'build-dmg! "hdiutil did not produce a nonempty DMG"))
      (rename-file-or-directory output target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (when (and scratch (directory-exists? scratch)
                   (not (file-exists? (build-path scratch "mount-pending"))))
          (delete-directory/files scratch))))))

;; Explicit sizing avoids hdiutil's srcfolder estimator following the
;; Applications symlink. Mount at our own private path, never parse localized
;; attach output or assume that a volume name is unique.
(define (build-sized-image! root scratch output volume-name ditto hdiutil du run pause)
  (define size-text
    (with-output-to-string
      (lambda ()
        (unless (run du "-sk" (path->string root))
          (error 'build-dmg! "du failed")))))
  (define match (regexp-match #px"^([0-9]+)[ \t]" size-text))
  (unless match (error 'build-dmg! "invalid du output"))
  (define kb (string->number (cadr match)))
  (define mb (+ (quotient (+ kb 1023) 1024) (quotient kb 10240) 64))
  (define rw (build-path scratch "writable.dmg"))
  (define mount (build-path scratch "mount"))
  (make-directory mount)
  ;; Empty images default to writable UDRW. hdiutil rejects -format
  ;; unless -srcfolder or -srcdevice is supplied.
  (unless (run hdiutil "create" "-fs" "HFS+"
               "-volname" volume-name "-size" (format "~am" mb) (path->string rw))
    (error 'build-dmg! "hdiutil writable image creation failed"))
  ;; If attach is interrupted, still attempt detach. Never recursively delete
  ;; a mount point after a failed detach: the caller's cleanup must not walk
  ;; a live filesystem. The mount itself is inside a private directory.
  (define attached? #f)
  (define marker (build-path scratch "mount-pending"))
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (display-to-file "attach pending" marker)
        (unless (run hdiutil "attach" (path->string rw) "-nobrowse"
                     "-noautoopen" "-readwrite" "-mountpoint" (path->string mount))
          (error 'build-dmg! "hdiutil attach failed"))
        (set! attached? #t))
      (unless (run ditto (path->string root) (path->string mount))
        (error 'build-dmg! "ditto failed copying mounted image")))
    (lambda ()
      (parameterize-break #f
        (when attached?
          (unless (let retry ([remaining 5])
                    (cond
                      [(run hdiutil "detach" (path->string mount)) #t]
                      [(= remaining 1) #f]
                      [else (pause 1) (retry (sub1 remaining))]))
            (error 'build-dmg! "could not detach image; preserved private staging at ~a" scratch))
          (set! attached? #f)
          (delete-file marker)))))
  (unless (run hdiutil "convert" (path->string rw) "-format" "UDZO"
               "-o" (path->string output))
    (error 'build-dmg! "hdiutil convert failed")))
