#lang racket/base

;; Extracted from MIT implementations in Rivet and Glaze.
(provide default-license-notice text->rtf)

(define default-license-notice
  "This software is distributed under the terms of its accompanying license. The complete license text ships with the application. By continuing the installation you accept those terms.")

(define (rtf-escape-char ch)
  (define code (char->integer ch))
  (case ch
    [(#\\) "\\\\"]
    [(#\{) "\\{"]
    [(#\}) "\\}"]
    [(#\newline) "\\par\n"]
    [(#\return) ""]
    [(#\tab) "\\tab "]
    [else
     (cond
       [(< code 128) (string ch)]
       ;; RTF \uN takes a signed 16-bit code unit.
       [(<= code #xFFFF)
        (format "\\u~a?"
                (if (>= code #x8000)
                    (- code #x10000)
                    code))]
       [else
        (define value (- code #x10000))
        (format "\\u~a?\\u~a?"
                (- (+ #xD800 (quotient value #x400)) #x10000)
                (- (+ #xDC00 (remainder value #x400)) #x10000))])]))

(define (text->rtf text)
  (string-append
   "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\fswiss\\fcharset0 Segoe UI;}}\\fs18 "
   (apply string-append (map rtf-escape-char (string->list text)))
   "\\par}"))
