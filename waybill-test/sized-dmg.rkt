#lang racket/base
(module+ test
  (require rackunit racket/file racket/path waybill/packaging/dmg)
  ;; Creating a Unix Applications symlink is not supported on every Windows
  ;; runner. This workflow is intended for macOS; simulate it on Unix hosts.
  (unless (eq? (system-type 'os) 'windows)
    (define tmp (make-temporary-file "sized-dmg-test-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define app (build-path tmp "Demo.app"))
        (define dest (build-path tmp "Demo.dmg"))
        (make-directory app)
        (display-to-file "old" dest)
        (define calls '())
        (define (runner mode)
          (lambda (tool . args)
            (cond
              [(eq? tool 'du) (display "1024\tfixture\n") #t]
              [(eq? tool 'ditto)
               (if (directory-exists? (cadr args))
                   (not (eq? mode 'copy-fail))
                   (begin (make-directory (cadr args)) #t))]
              [else
               (define command (car args))
               (set! calls (append calls (list command)))
               (cond
                 [(equal? command "create")
                  (check-false (member "-format" args))
                  (check-not-false (member "-size" args))
                  (check-not-false (member "HFS+" args))
                  (display-to-file "rw" (car (reverse args))) #t]
                 [(equal? command "attach")
                  (check-not-false (member "-mountpoint" args)) #t]
                 [(equal? command "detach")
                  (check-equal? (length args) 2)
                  (case mode
                    [(detach-fail) #f]
                    [(detach-retry) (>= (length (filter (lambda (x) (equal? x "detach")) calls)) 3)]
                    [else #t])]
                 [(equal? command "convert")
                  (display-to-file "new" (car (reverse args))) #t]
                 [else #f])])))
        (define (build mode)
          (set! calls '())
          (build-dmg! app dest #:volume-name "Demo" #:strategy 'sized
                      #:ditto 'ditto #:hdiutil 'hdiutil #:du 'du #:sleep void #:run (runner mode)))
        (check-exn #rx"copying" (lambda () (build 'copy-fail)))
        (check-equal? calls '("create" "attach" "detach"))
        (check-equal? (file->string dest) "old")
        (check-equal? (length (directory-list tmp)) 2)
        (check-equal? (build 'ok) dest)
        (check-equal? calls '("create" "attach" "detach" "convert"))
        (check-equal? (file->string dest) "new")
        (check-equal? (build 'detach-retry) dest)
        (check-equal? calls '("create" "attach" "detach" "detach" "detach" "convert"))
        (check-exn #rx"could not detach" (lambda () (build 'detach-fail)))
        (check-equal? calls '("create" "attach" "detach" "detach" "detach" "detach" "detach"))
        (check-equal? (file->string dest) "new")
        (check-equal? (length (directory-list tmp)) 3))
      (lambda () (delete-directory/files tmp)))))
