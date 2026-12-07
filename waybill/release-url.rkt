#lang racket/base

(require net/url racket/list)
(provide release-sibling-url)

;; Restrict this convenience helper to ordinary, unambiguous release paths.
;; Opaque and presigned asset URLs must be supplied explicitly by callers.
(define (release-segment? segment)
  (and (string? segment)
       (positive? (string-length segment))
       (not (member segment '("." "..")))
       (for/and ([ch (in-string segment)])
         (or (char<=? #\a ch #\z)
             (char<=? #\A ch #\Z)
             (char<=? #\0 ch #\9)
             (memv ch '(#\- #\_ #\. #\~))))))

(define (release-sibling-url base-url filename)
  (unless (release-segment? filename)
    (raise-argument-error 'release-sibling-url
                          "single non-dot ASCII unreserved filename" filename))
  (define (invalid-base)
    ;; Do not include the URL: its query may contain credentials.
    (error 'release-sibling-url "expected an absolute HTTPS release file URL with unambiguous path segments and no userinfo"))
  (unless (and (string? base-url)
               (regexp-match? #px"^https://" base-url)
               (for/and ([ch (in-string base-url)])
                 (and (> (char->integer ch) 32)
                      (not (= (char->integer ch) 127))
                      (not (char=? ch #\\)))))
    (invalid-base))
  (define u (with-handlers ([exn:fail? (lambda (_) (invalid-base))])
              (string->url base-url)))
  (define port (url-port u))
  (define segments (url-path u))
  (unless (and (equal? (url-scheme u) "https")
               (string? (url-host u))
               (positive? (string-length (url-host u)))
               (not (url-user u))
               (or (not port) (and (exact-integer? port) (<= 1 port 65535)))
               (url-path-absolute? u)
               (pair? segments)
               (for/and ([segment (in-list segments)])
                 (and (null? (path/param-param segment))
                      (release-segment? (path/param-path segment)))))
    (invalid-base))
  (url->string
   (struct-copy url u
     [path (append (drop-right segments 1) (list (path/param filename '())))]
     [query '()]
     [fragment #f])))
