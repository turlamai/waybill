#lang racket/base
(require racket/date racket/list racket/string)
(provide parse-retry-after)

(define months '("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))
(define short-days '("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat"))
(define long-days '("Sunday" "Monday" "Tuesday" "Wednesday" "Thursday" "Friday" "Saturday"))

;; Validate calendar fields and weekday rather than allowing normalization.
(define (date-delay weekday day month year hour minute second now)
  (with-handlers ([exn:fail? (lambda (_) 'invalid)])
    (define mon (add1 (index-of months month)))
    (define d (string->number day))
    (define h (string->number hour))
    (define m (string->number minute))
    (define s (string->number second))
    (define t (find-seconds s m h d mon year #f))
    (define actual (seconds->date t #f))
    (unless (and (<= 0 s 59) (<= 0 m 59) (<= 0 h 23)
                 (= d (date-day actual)) (= mon (date-month actual))
                 (= year (date-year actual)) (= h (date-hour actual))
                 (= m (date-minute actual)) (= s (date-second actual))
                 (or (equal? weekday (list-ref short-days (date-week-day actual)))
                     (equal? weekday (list-ref long-days (date-week-day actual)))))
      (error 'date-delay "invalid date"))
    (max 0 (- t now))))

(define (two-digit-year yy day month hour minute second now)
  ;; RFC 9110: a two-digit year more than 50 years ahead belongs
  ;; to the most recent past year with the same final two digits.
  (define today (seconds->date now #f))
  (define y (date-year today))
  (define limit (+ y 50))
  (define candidate (+ (* 100 (quotient limit 100)) (string->number yy)))
  (define (later? a b)
    (cond [(null? a) #f]
          [(> (car a) (car b)) #t]
          [(< (car a) (car b)) #f]
          [else (later? (cdr a) (cdr b))]))
  (if (or (> candidate limit)
          (and (= candidate limit)
               (later? (list (add1 (index-of months month)) (string->number day)
                             (string->number hour) (string->number minute) (string->number second))
                       (list (date-month today) (date-day today) (date-hour today)
                             (date-minute today) (date-second today)))))
      (- candidate 100)
      candidate))

(define (parse-value value now)
  (cond
    [(regexp-match? #px"^[0-9]+$" value) (string->number value)]
    [else
     (with-handlers ([exn:fail? (lambda (_) 'invalid)])
       (define imf
         (regexp-match #px"^([A-Z][a-z]{2}), ([0-9]{2}) ([A-Z][a-z]{2}) ([0-9]{4}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) GMT$" value))
       (define rfc850
         (regexp-match #px"^([A-Z][a-z]+), ([0-9]{2})-([A-Z][a-z]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) GMT$" value))
       (define asctime
         (regexp-match #px"^([A-Z][a-z]{2}) ([A-Z][a-z]{2}) ( [0-9]|[0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) ([0-9]{4})$" value))
       (cond
         [(and imf (member (list-ref imf 1) short-days))
          (apply date-delay
                 (append (take (cdr imf) 3)
                         (list (string->number (list-ref imf 4)))
                         (drop imf 5) (list now)))]
         [(and rfc850 (member (list-ref rfc850 1) long-days))
          (define day (list-ref rfc850 2))
          (define month (list-ref rfc850 3))
          (define year (two-digit-year (list-ref rfc850 4) day month
                                      (list-ref rfc850 5) (list-ref rfc850 6)
                                      (list-ref rfc850 7) now))
          (apply date-delay (append (list (list-ref rfc850 1) day month year)
                                    (drop rfc850 5) (list now)))]
         [(and asctime (member (list-ref asctime 1) short-days))
          (date-delay (list-ref asctime 1) (string-trim (list-ref asctime 3))
                      (list-ref asctime 2) (string->number (list-ref asctime 7))
                      (list-ref asctime 4) (list-ref asctime 5) (list-ref asctime 6) now)]
         [else 'invalid]))]))

;; #f is absent; 'invalid is deliberately distinguishable from absence.
(define (parse-retry-after headers [now (current-seconds)])
  (define values
    (for/list ([header (in-list headers)]
               #:do [(define m (regexp-match #rx#"^(?i:retry-after):[ \t]*(.*)$" header))]
               #:when m)
      (string-trim (bytes->string/latin-1 (cadr m)))))
  (cond [(null? values) #f]
        [(pair? (cdr values)) 'invalid]
        [else (parse-value (car values) now)]))
