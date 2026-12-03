#lang racket/base
(module+ test
  (require rackunit racket/file racket/port file/gunzip waybill/packaging/reproducible-tar)
  (define tmp (make-temporary-file "reproducible-tar-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (display-to-file "hello" (build-path tmp "z.txt"))
      (display-to-file "world" (build-path tmp "a.txt"))
      (define first (tar-directory->bytes tmp))
      (file-or-directory-modify-seconds (build-path tmp "z.txt") 1700000000)
      (check-equal? first (tar-directory->bytes tmp))
      (check-equal? (subbytes first 0 5) #"a.txt")
      (check-equal? (subbytes first 136 147) #"00000000000")
      (check-equal? (remainder (bytes-length first) 10240) 0)
      (define compressed (gzip-archive-bytes first))
      (check-equal? compressed (gzip-archive-bytes first))
      (check-equal? (subbytes compressed 4 8) (make-bytes 4 0))
      (define restored (open-output-bytes))
      (gunzip-through-ports (open-input-bytes compressed) restored)
      (check-equal? (get-output-bytes restored) first)
      (check-equal? (subbytes (tar-directory->bytes tmp #:root-name "demo") 0 10)
                    #"demo/a.txt"))
    (lambda () (delete-directory/files tmp))))
