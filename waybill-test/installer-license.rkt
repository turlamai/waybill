#lang racket/base
(module+ test
  (require rackunit racket/string waybill/packaging/license)
  (check-true (string-prefix? (text->rtf "") "{\\rtf1"))
  (check-true (string-suffix? (text->rtf "") "\\par}"))
  (check-true (string-contains? (text->rtf "{\\}") "\\{\\\\\\}"))
  (check-true (string-contains? (text->rtf "a\r\nb\tc") "a\\par\nb\\tab c"))
  (check-true (string-contains? (text->rtf "中") "\\u20013?"))
  (check-true (string-contains? (text->rtf "😀") "\\u-10179?\\u-8704?"))
  (check-true (string-contains? (text->rtf default-license-notice) default-license-notice)))
