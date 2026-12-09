#lang racket/base
(require racket/file racket/list racket/path racket/string racket/port)
(provide directory-tree-sha256 verify-directory-tree!
         tree-integrity-profile tree-integrity-maximum-entries
         exn:fail:tree-integrity? exn:fail:tree-integrity-reason)

(define tree-integrity-profile "plain-tree-v1")
(define tree-integrity-maximum-entries 16384)
(define maximum-depth 32)
(define maximum-path-bytes 1024)

(struct exn:fail:tree-integrity exn:fail (reason) #:transparent)
(define (reject reason)
  (raise (exn:fail:tree-integrity
          (format "directory integrity: ~a" reason)
          (current-continuation-marks) reason)))

(define (hex bytes)
  (apply string-append
         (for/list ([b (in-bytes bytes)])
           (define h (number->string b 16))
           (if (= (string-length h) 1) (string-append "0" h) h))))

;; A deliberately restricted profile. No path normalization or locale
;; dependent sorting of names; ASCII names and slash separators only.
(define (component-name path)
  (define raw (path->bytes path))
  (unless (and (regexp-match? #rx#"^[A-Za-z0-9._ -]+$" raw)
               (not (regexp-match? #rx#"[ .]$" raw))
               (not (regexp-match? #px#"(?i:^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$))" raw)))
    (reject 'tree-unsupported-name))
  (bytes->string/utf-8 raw))

(define (directory-tree-sha256 root #:maximum-bytes maximum)
  (unless (exact-nonnegative-integer? maximum)
    (raise-argument-error 'directory-tree-sha256 "exact-nonnegative-integer?" maximum))
  (define records (open-output-bytes))
  (define total 0)
  (define entries 0)
  (display "waybill-plain-tree-v1\n" records)
  (define (record prefix mode name [size #f] [digest #f])
    (fprintf records "~a ~a ~a:~a" prefix mode (string-length name) name)
    (when size (fprintf records " ~a ~a" size digest))
    (newline records))
  (define (visit path relative depth root?)
    (when (or (> depth maximum-depth)
              (> (string-length relative) maximum-path-bytes))
      (reject 'tree-limit))
    (set! entries (add1 entries))
    (when (> entries tree-integrity-maximum-entries) (reject 'tree-limit))
    ;; Reject links before stat/open, including Windows directory links.
    (define kind (file-or-directory-type path #t))
    (unless (memq kind '(file directory)) (reject 'tree-unsupported-entry))
    (when (and root? (not (eq? kind 'directory))) (reject 'tree-unsupported-entry))
    (define stat (file-or-directory-stat path #t))
    (define mode (hash-ref stat 'mode))
    (define type (bitwise-and mode #o170000))
    (unless (and (= type (if (eq? kind 'directory) #o040000 #o100000))
                 (zero? (bitwise-and mode #o7000)))
      (reject 'tree-unsupported-entry))
    (define permissions (bitwise-and mode #o777))
    (case kind
      [(directory)
       (record "D" permissions relative)
       ;; directory-list itself allocates the immediate listing; the
       ;; fixed entry limit bounds accepted records, not OS allocations.
       (define children (directory-list path))
       (when (> (+ entries (length children)) tree-integrity-maximum-entries)
         (reject 'tree-limit))
       (define named
         (sort (for/list ([child (in-list children)])
                 (cons (component-name child) child))
               string<? #:key car))
       (define seen (make-hash))
       (for ([pair (in-list named)])
         (define name (car pair))
         (define folded (string-downcase name))
         (when (hash-has-key? seen folded) (reject 'tree-unsupported-name))
         (hash-set! seen folded #t)
         (visit (build-path path (cdr pair))
                (if (string=? relative "") name (string-append relative "/" name))
                (add1 depth) #f))]
      [(file)
       (unless (= (hash-ref stat 'hardlink-count) 1)
         (reject 'tree-unsupported-entry))
       (define size (hash-ref stat 'size))
       (set! total (+ total size))
       (when (> total maximum) (reject 'tree-limit))
       (define digest
         (call-with-input-file path
           (lambda (in)
             ;; Hash only the stat-declared length; detect truncation or
             ;; growth. This is not protection against concurrent writes.
             (define limited (make-limited-input-port in size #f))
             (define result (hex (sha256-bytes limited)))
             (unless (and (= (file-position in) size)
                          (eof-object? (peek-byte in)))
               (reject 'tree-changed))
             result)
           #:mode 'binary))
       (record "F" permissions relative size digest)]))
  (visit root "" 0 #t)
  (hex (sha256-bytes (get-output-bytes records))))

(define (verify-directory-tree! root digest #:maximum-bytes maximum)
  (unless (and (string? digest) (regexp-match? #px"^[0-9a-fA-F]{64}$" digest))
    (raise-argument-error 'verify-directory-tree! "64 hexadecimal SHA-256 digits" digest))
  (unless (string-ci=? digest (directory-tree-sha256 root #:maximum-bytes maximum))
    (reject 'tree-digest-mismatch))
  root)
