#lang racket/base
(module+ test
  (require rackunit racket/date waybill/private/retry-after)
  (define now (find-seconds 30 49 8 6 11 1994 #f))
  (define (parse value [clock now])
    (parse-retry-after (list (bytes-append #"Retry-After: " value)) clock))
  (check-false (parse-retry-after (list #"Date: whatever") now))
  (check-equal? (parse #"0") 0)
  (check-equal? (parse #"  120 ") 120)
  (check-equal? (parse-retry-after (list #"rEtRy-AfTeR: 4") now) 4)
  (for ([form (in-list '(#"Sun, 06 Nov 1994 08:49:37 GMT"
                         #"Sunday, 06-Nov-94 08:49:37 GMT"
                         #"Sun Nov  6 08:49:37 1994"))])
    (check-equal? (parse form) 7)
    (check-equal? (parse form (+ now 8)) 0))
  ;; At the 50-year boundary, 94 refers to 1994, not 2094.
  (check-equal? (parse #"Sunday, 06-Nov-94 08:49:37 GMT"
                       (find-seconds 0 0 0 1 1 2044 #f)) 0)
  (for ([bad (in-list '(#"" #"-1" #"+1" #"1.5" #"1, 2"
                        #"Mon, 06 Nov 1994 08:49:37 GMT"
                        #"Sun, 31 Nov 1994 08:49:37 GMT"
                        #"Sun, 06 Nov 1994 08:49:60 GMT"
                        #"Sun, 06 Nov 1994 08:49:37 PST"))])
    (check-eq? (parse bad) 'invalid))
  (check-eq? (parse-retry-after (list #"Retry-After: 1" #"retry-after: 2") now) 'invalid))
